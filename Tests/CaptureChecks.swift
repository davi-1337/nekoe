import AVFoundation
import Carbon

/// No permissions, global monitors, audio devices or injected events are used.
@main
struct CaptureChecks {
    private static func check(_ condition: Bool, line: Int = #line) {
        guard condition else {
            print("CaptureChecks failed at line \(line)")
            exit(1)
        }
    }

    private static func gestures() {
        var fn = HoldGesture(.function)
        check(fn.flags(kVK_LeftArrow, .maskSecondaryFn) == nil)
        check(fn.keyDown(kVK_UpArrow, repeated: false) == nil)
        check(fn.flags(kVK_Function, [.maskSecondaryFn, .maskCommand]) == nil)
        check(fn.flags(kVK_Function, []) == nil)

        for _ in 0..<24 {
            check(fn.flags(kVK_Function, .maskSecondaryFn) == .press)
            check(fn.flags(kVK_Function, .maskSecondaryFn) == nil)
            check(fn.keyDown(kVK_Space, repeated: true) == nil)
            // Simulate a Mac where the queried flags disappear mid-hold
            // and Fn never shows up in the physical key-state table.
            for i in 1...700 {
                check(fn.sample(physical: false, modifier: i < 3, missed: false,
                                       now: Double(i) * 0.12) == nil)
            }
            check(fn.held)
            check(fn.flags(kVK_Function, []) == .release)
            check(fn.flags(kVK_Function, []) == nil)
        }
        check(fn.keyDown(kVK_Escape, repeated: false) == .cancel)
        check(fn.flags(kVK_Function, .maskSecondaryFn) == .press)
        check(fn.keyDown(kVK_Escape, repeated: false) == .cancel)
        check(fn.flags(kVK_Function, .maskSecondaryFn) == nil)
        check(fn.flags(kVK_Function, []) == nil)
        check(fn.flags(kVK_Function, .maskSecondaryFn) == .press)
        check(fn.keyDown(kVK_DownArrow, repeated: false) == .cancel)
        check(fn.flags(kVK_Function, []) == nil)

        // A brief polling glitch is ignored. A sustained validated key-up
        // can recover an omitted flagsChanged event exactly once.
        check(fn.edge(true) == .press)
        for i in 0..<10 {
            check(fn.sample(physical: true, modifier: false, missed: true, now: Double(i)) == nil)
        }
        check(fn.sample(physical: false, modifier: false, missed: true, now: 10) == nil)
        check(fn.sample(physical: false, modifier: false, missed: true, now: 10.4) == nil)
        check(fn.sample(physical: false, modifier: true, missed: true, now: 10.5) == nil)
        check(fn.sample(physical: false, modifier: false, missed: true, now: 11) == nil)
        check(fn.sample(physical: false, modifier: false, missed: true, now: 11.6) == .release)
        check(fn.edge(false) == nil)

        var option = HoldGesture(.rightOption)
        check(option.flags(kVK_Option, .maskAlternate) == nil)
        let left = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        check(option.flags(kVK_RightOption, [.maskAlternate, left]) == nil)
        check(option.flags(kVK_Option, []) == nil)
        check(option.flags(kVK_RightOption, .maskAlternate) == .press)
        check(option.flags(kVK_RightOption, []) == .release)
        check(option.flags(kVK_RightOption, .maskAlternate) == .press)
        check(option.flags(kVK_Shift, [.maskAlternate, .maskShift]) == .cancel)
        check(option.flags(kVK_RightOption, []) == nil)

        var chord = HoldGesture(.chord)
        check(chord.edge(true) == .press)
        check(chord.keyDown(kVK_Space, repeated: false) == nil)
        check(chord.edge(true) == nil)
        check(chord.flags(kVK_Control, .maskAlternate) == .release)
        check(chord.edge(false) == nil)
        check(chord.edge(true) == .press)
        check(chord.edge(false) == .release)
    }

    private static func pipe(_ rate: Double, _ channels: UInt32) throws -> (CapturePipe, AVAudioPCMBuffer) {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)!
        let pipe = try CapturePipe(format: format, level: {
            check($0.isFinite && (0...1).contains($0))
        }, failure: { check(false) })
        return (pipe, audio)
    }

    private static func tone(_ rate: Double, channels: UInt32, seconds: Int) throws {
        let (pipe, buffer) = try pipe(rate, channels)
        var written = 0
        let total = Int(rate) * seconds
        let chunks = [511, 128, 3, 320, 4096, 1023, 8192]
        let angle = 2 * Double.pi * 440 / rate
        var i = 0
        var preview = Data()
        let data = buffer.floatChannelData!
        while written < total {
            let count = min(total - written, chunks[i % chunks.count])
            buffer.frameLength = AVAudioFrameCount(count)
            for j in 0..<count {
                let position = written + j
                let inPause = position >= Int(rate) && position < Int(rate) * (seconds - 1)
                data[0][j] = inPause ? 0 : 0.5 * Float(sin(angle * Double(position)))
                if channels == 2 { data[1][j] = 0 }
            }
            pipe.receive(buffer.frameLength, buffer.audioBufferList)
            written += count
            i += 1
            if i % 8 == 0 {
                let bytes = pipe.snapshot()
                if preview.isEmpty, written > Int(rate / 2) { preview = bytes }
            }
        }
        let final = pipe.close()
        check(!preview.isEmpty && final.starts(with: preview))
        check(abs(final.count / 2 - seconds * 16_000) <= 1)
        // Read explicitly in little-endian order. Test a sample in the first
        // second, in a long pause, and after speech resumes near the end.
        func sample(_ index: Int) -> Int {
            let lo = UInt16(final[index * 2])
            let hi = UInt16(final[index * 2 + 1]) << 8
            return Int(Int16(bitPattern: lo | hi))
        }
        let peak = 16384 / Int(channels)
        check(abs(sample(8100) + peak) < 80)
        check(abs(sample(24000)) <= 1)
        check(abs(sample((seconds - 1) * 16_000 + 8100) + peak) < 80)
        check(pipe.close().isEmpty && pipe.snapshot().isEmpty)
        print("✓ \(Int(rate)) Hz × \(channels), \(seconds)s, \(final.count) PCM bytes")
    }

    private static func failures() throws {
        let (empty, _) = try pipe(48_000, 1)
        check(empty.close().isEmpty)
        let (cancel, buffer) = try pipe(16_000, 1)
        buffer.frameLength = 8192
        buffer.floatChannelData![0].update(repeating: 0.25, count: 8192)
        cancel.receive(buffer.frameLength, buffer.audioBufferList)
        check(!cancel.snapshot().isEmpty)
        check(cancel.close(discard: true).isEmpty)
        check(cancel.snapshot().isEmpty)
        for mode in ["overrun", "invalid", "limit"] {
            let failure = DispatchSemaphore(value: 0)
            let pipe = try CapturePipe(format: buffer.format, seconds: 1, level: { _ in },
                                       failure: { failure.signal() })
            switch mode {
            case "overrun": pipe.receive(8193, buffer.audioBufferList)
            case "invalid":
                buffer.floatChannelData![0][1] = .nan
                pipe.receive(buffer.frameLength, buffer.audioBufferList)
                buffer.floatChannelData![0][1] = 0
            default:
                pipe.receive(buffer.frameLength, buffer.audioBufferList)
                pipe.receive(buffer.frameLength, buffer.audioBufferList)
            }
            check(failure.wait(timeout: .now() + 2) == .success)
            check(pipe.close().isEmpty)
            check(failure.wait(timeout: .now()) == .timedOut)
        }
    }

    @MainActor
    static func main() throws {
        gestures()
        let mic = Microphone()
        mic.cancel()
        check(mic.stop().isEmpty && mic.snapshot().isEmpty)
        for rate in [8_000, 16_000, 44_100, 48_000, 96_000] {
            try tone(Double(rate), channels: 1, seconds: 4)
        }
        try tone(48_000, channels: 2, seconds: 90)
        try failures()
        print("✓ Hold gestures, previews, repeated takes, cancellation and audio errors")
    }
}
