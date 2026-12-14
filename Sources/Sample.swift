import AVFoundation

struct Sample {
    let pcm: Data
    let wav: Data
    let language: SpokenLanguage

    enum Problem: Error { case synthesis, format }

    // macOS renders just this fixed sentence. No user recording reaches disk.
    static func make(english: Bool) throws -> Sample {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("nekoe-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let url = root.appendingPathComponent("example.wav")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        child.arguments = ["-v", english ? "Samantha" : "Luciana",
                           "--data-format=LEI16@16000", "--file-format=WAVE", "-o", url.path,
                           english ? "If there's room, book it for Tuesday, sorry, Thursday morning."
                                   : "Se tiver vaga, reserva pra terça, perdão, quinta de manhã."]
        child.standardError = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        let watchdog = DispatchWorkItem { if child.isRunning { child.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: watchdog)
        child.waitUntilExit()
        watchdog.cancel()
        guard child.terminationStatus == 0 else { throw Problem.synthesis }
        let pcm = try read(url)
        return Sample(pcm: pcm, wav: try Data(contentsOf: url), language: english ? .en : .pt)
    }

    static func read(_ url: URL) throws -> Data {
        let audio = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: false)
        let format = audio.processingFormat
        guard format.channelCount == 1, format.sampleRate == 16_000,
              (1...1_440_000).contains(audio.length),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: .init(audio.length)) else {
            throw Problem.format
        }
        try audio.read(into: buf)
        guard let ptr = buf.int16ChannelData?.pointee else { throw Problem.format }
        return Data(bytes: ptr, count: 2 * Int(buf.frameLength))
    }
}
