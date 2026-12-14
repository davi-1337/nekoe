import AVFoundation
import AudioToolbox

enum CaptureFailure: Error { case permission, busy, device, format, conversion, overflow }

/// Streaming mono conversion. Reusing the converter preserves its filter state
/// between input blocks. Only the final drain sends end-of-stream.
final class SpeechPCM {
    private let converter: AVAudioConverter
    private let output: AVAudioPCMBuffer
    private let frameLimit: Int
    private var received = 0
    private var meterFrames = 0
    private var energy: Float = 0
    private(set) var bytes = Data()

    init(mono: AVAudioFormat, frameLimit: Int) throws {
        guard let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: mono, to: target),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 4096)
        else { throw CaptureFailure.conversion }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        self.converter = converter
        self.output = output
        self.frameLimit = frameLimit
    }

    func append(_ input: AVAudioPCMBuffer?, level: (Float) -> Void) throws {
        received += Int(input?.frameLength ?? 0)
        let expected = Int((Double(received) * 16_000 / converter.inputFormat.sampleRate).rounded())
        guard expected <= frameLimit else { throw CaptureFailure.overflow }
        // AVAudioConverter synchronously pulls through this block, one call at a
        // time. The supplied buffer is never reused until conversion returns.
        nonisolated(unsafe) let source = input
        nonisolated(unsafe) var consumed = false
        while true {
            output.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, request in
                if let source, !consumed {
                    consumed = true
                    request.pointee = .haveData
                    return source
                }
                request.pointee = source == nil ? .endOfStream : .noDataNow
                return nil
            }
            guard status != .error, error == nil, let samples = output.floatChannelData?[0]
            else { throw CaptureFailure.conversion }
            let count = min(Int(output.frameLength), expected - bytes.count / 2)
            if count > 0 {
                var chunk = [Int16](repeating: 0, count: count)
                for i in 0..<count {
                    guard samples[i].isFinite else { throw CaptureFailure.conversion }
                    let x = min(1, max(-1, samples[i]))
                    chunk[i] = Int16(clamping: Int((x * 32768).rounded())).littleEndian
                    energy += x * x
                }
                chunk.withUnsafeBytes { bytes.append(contentsOf: $0) }
                meterFrames += count
                if meterFrames >= 480 {
                    let rms = sqrt(energy / Float(meterFrames))
                    level(min(1, max(0, (20 * log10(max(rms, 0.00001)) + 60) / 54)))
                    energy = 0
                    meterFrames = 0
                }
            }
            if status == .inputRanDry || status == .endOfStream { break }
            guard output.frameLength > 0 else { throw CaptureFailure.conversion }
        }
        if input == nil, abs(expected - bytes.count / 2) > 1 { throw CaptureFailure.conversion }
    }
}

/// One producer (the audio I/O thread), one consumer (the conversion queue).
/// The callback only downmixes into preallocated slots and signals the queue.
/// Any overflow invalidates this take. No incomplete dictation is delivered.
final class CapturePipe: @unchecked Sendable {
    private final class Slot {
        let pcm: AVAudioPCMBuffer
        let dst: UnsafeMutablePointer<Float>
        var length: AVAudioFrameCount = 0

        init(_ format: AVAudioFormat) throws {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
                  let dst = pcm.floatChannelData?[0] else { throw CaptureFailure.format }
            self.pcm = pcm
            self.dst = dst
        }
    }

    private let slots: [Slot]
    private let channels: Int
    private let available: DispatchSemaphore
    private let filled = DispatchSemaphore(value: 0)
    private let queue = DispatchQueue(label: "nekoe.pcm", qos: .userInitiated)
    private let signal: DispatchSourceUserDataOr
    private let level: @Sendable (Float) -> Void
    private let failure: @Sendable () -> Void

    // Written exclusively on the audio I/O thread until the engine stops.
    private var write = 0
    private var lost = false
    // Accessed exclusively on the serial conversion queue.
    private var read = 0
    private var pcm: SpeechPCM?
    private var failed = false

    init(format: AVAudioFormat, seconds: Int = 92, level: @escaping @Sendable (Float) -> Void,
         failure: @escaping @Sendable () -> Void) throws {
        guard (8_000...384_000).contains(format.sampleRate), (1...32).contains(format.channelCount),
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
        else { throw CaptureFailure.format }
        self.level = level
        self.failure = failure
        channels = Int(format.channelCount)
        slots = try (0..<32).map { _ in try Slot(mono) }
        available = DispatchSemaphore(value: slots.count)
        pcm = try SpeechPCM(mono: mono, frameLimit: seconds * 16_000)
        signal = DispatchSource.makeUserDataOrSource(queue: queue)
        signal.setEventHandler { [weak self] in
            guard let self, self.pcm != nil else { return }
            if self.signal.data & 2 != 0 { self.fail() }
            self.drain()
        }
        signal.activate()
    }

    func receive(_ count: AVAudioFrameCount, _ input: UnsafePointer<AudioBufferList>) {
        guard count > 0, !lost else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard count <= 8192, buffers.count == channels, available.wait(timeout: .now()) == .success
        else { drop(); return }
        let slot = slots[write]
        for c in 0..<channels {
            let src = buffers[c]
            guard src.mNumberChannels == 1, src.mDataByteSize >= count * 4, let raw = src.mData
            else { available.signal(); drop(); return }
            let x = raw.assumingMemoryBound(to: Float.self)
            if c == 0 { slot.dst.update(from: x, count: Int(count)) }
            else { for i in 0..<Int(count) { slot.dst[i] += x[i] } }
        }
        if channels > 1 {
            let scale = 1 / Float(channels)
            for i in 0..<Int(count) { slot.dst[i] *= scale }
        }
        slot.length = count
        write = (write + 1) % slots.count
        filled.signal()
        signal.or(data: 1)
    }

    private func drop() {
        lost = true
        signal.or(data: 2)
    }

    private func fail() {
        guard !failed else { return }
        failed = true
        failure()
    }

    private func drain() {
        while filled.wait(timeout: .now()) == .success {
            let slot = slots[read]
            read = (read + 1) % slots.count
            defer { available.signal() }
            guard !failed else { continue }
            slot.pcm.frameLength = slot.length
            do { try pcm?.append(slot.pcm, level: level) } catch { fail() }
        }
    }

    /// Cumulative, immutable bytes. Previews never consume the final recording.
    func snapshot() -> Data {
        queue.sync {
            guard let pcm else { return Data() }
            drain()
            return failed ? Data() : pcm.bytes
        }
    }

    /// The engine must have stopped before this call.
    func close(discard: Bool = false) -> Data {
        signal.cancel()
        return queue.sync {
            defer { pcm = nil }
            guard let pcm, !discard else { return Data() }
            if lost { fail() }
            drain()
            guard !failed else { return Data() }
            do { try pcm.append(nil, level: level) } catch { fail(); return Data() }
            return pcm.bytes
        }
    }
}

@MainActor
final class Microphone {
    static var authorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static func requestAccess(_ done: @escaping @MainActor @Sendable () -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { done() } }
    }

    private var engine: AVAudioEngine?
    private var pipe: CapturePipe?
    private var observer: NSObjectProtocol?
    private var generation = 0
    private var device: AudioDeviceID?
    private var format: AVAudioFormat?

    isolated deinit { cancel() }

    private func deviceID(_ engine: AVAudioEngine) -> AudioDeviceID? {
        guard let unit = engine.inputNode.audioUnit else { return nil }
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                   kAudioUnitScope_Global, 0, &id, &size) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    private func current(_ engine: AVAudioEngine) -> Bool {
        engine.isRunning && device == deviceID(engine) &&
            format == engine.inputNode.outputFormat(forBus: 0)
    }

    func start(level: @escaping @MainActor @Sendable (Float) -> Void,
               failure: @escaping @MainActor @Sendable () -> Void) throws {
        guard engine == nil else { throw CaptureFailure.busy }
        guard Self.authorized else { throw CaptureFailure.permission }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard input.inputFormat(forBus: 0).sampleRate > 0 else { throw CaptureFailure.device }

        generation &+= 1
        let session = generation
        let pipe = try CapturePipe(format: format, level: { [weak self] value in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == session, self.engine != nil else { return }
                level(value)
            }
        }, failure: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == session, self.engine != nil else { return }
                self.cancel()
                failure()
            }
        })
        let sink = AVAudioSinkNode { @Sendable _, frames, data in
            pipe.receive(frames, data)
            return noErr
        }
        engine.attach(sink)
        engine.connect(input, to: sink, format: format)
        engine.prepare()
        do { try engine.start() } catch {
            engine.stop()
            _ = pipe.close(discard: true)
            throw CaptureFailure.device
        }
        self.format = format
        self.device = deviceID(engine)
        self.engine = engine
        self.pipe = pipe
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == session, let engine = self.engine,
                      !self.current(engine) else { return }
                self.cancel()
                failure()
            }
        }
    }

    func snapshot() -> Data { pipe?.snapshot() ?? Data() }

    func stop() -> Data { close(discard: false) }

    func cancel() { _ = close(discard: true) }

    private func close(discard: Bool) -> Data {
        generation &+= 1
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine, let pipe else { return Data() }
        self.engine = nil
        self.pipe = nil
        let invalid = discard || !current(engine)
        engine.stop()
        device = nil
        format = nil
        return pipe.close(discard: invalid)
    }
}
