import AppKit
import Carbon

/// An opt-in test using actual AX API calls. Only the disposable child
/// process is an eligible destination. Neither process asks for permission.
@main @MainActor
struct FieldProbe {
    static func fixture() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: -2800, y: -2800, width: 280, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Nekoe • test fixture"
        window.alphaValue = 0
        let original = NSTextView(frame: NSRect(x: 0, y: 0, width: 280, height: 80))
        let next = NSTextView(frame: NSRect(x: 0, y: 80, width: 280, height: 80))
        for field in [original, next] {
            field.isRichText = false
            window.contentView?.addSubview(field)
        }
        original.string = "Keep this text."
        next.string = "🐈 Antes: LACUNA. Depois!"
        window.orderBack(nil)
        window.makeFirstResponder(original)
        original.setSelectedRange(.init(location: 0, length: 4))
        DispatchQueue.global().async {
            while let command = readLine() {
                DispatchQueue.main.sync {
                    switch command {
                    case "focus":
                        window.makeFirstResponder(next)
                        next.setSelectedRange((next.string as NSString).range(of: "LACUNA"))
                        print("ready")
                    case "read":
                        print(original.string, "/", next.string)
                    default: print("unknown")
                    }
                    fflush(stdout)
                }
            }
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+75) { exit(2) }
        withExtendedLifetime(window) { app.run() }
    }

    static func main() throws {
        if CommandLine.arguments.contains("--fixture") { fixture(); return }
        signal(SIGPIPE, SIG_IGN)
        guard DesktopSession.unlocked else {
            print("Skipped. The desktop session is locked or inactive.")
            exit(77)
        }
        guard Insertion.trusted else {
            print("Skipped. The terminal does not have Accessibility access.")
            exit(77)
        }
        let child = Process()
        let input = Pipe(), output = Pipe()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        child.arguments = ["--fixture"]
        child.standardOutput = output
        child.standardInput = input
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        func command(_ name: String) -> String {
            input.fileHandleForWriting.write(Data((name+"\n").utf8))
            return String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let sender = Insertion(fixture: child)
        let flow = Dictation(engine: LocalEngine(folder: URL(fileURLWithPath: "Engine")))
        defer { flow.stop() }
        let audio = try Sample.make(english: false)
        var gesture = HoldGesture(.function)
        var done = false, success = false
        let start = ProcessInfo.processInfo.systemUptime
        var releasedAt = start
        flow.onEvent = { message in
            switch message {
            case .ready:
                precondition(gesture.flags(kVK_Function, .maskSecondaryFn) == .press)
                precondition(flow.start(.auto, edit: true))
                flow.preview(audio.pcm)
                precondition(gesture.flags(kVK_Function, []) == .release)
                releasedAt = ProcessInfo.processInfo.systemUptime
                flow.release(audio.pcm)
                precondition(command("focus") == "ready")
            case .editing:
                precondition(command("read") == "Keep this text. / 🐈 Antes: LACUNA. Depois!")
            case .finished(let result, let sample):
                defer { done = true }
                guard !sample, let text = result.text else { return }
                let change = NSPasteboard.general.changeCount
                do { try sender.insert(text, format: true) }
                catch { print("AX failed", error); return }
                let ms = Int((ProcessInfo.processInfo.systemUptime-releasedAt)*1000)
                let clipboardUnchanged = NSPasteboard.general.changeCount == change
                let after = command("read")
                print("Read back after \(ms) ms:", after)
                success = after == "Keep this text. / 🐈 Antes: Se tiver vaga, reserva para quinta de manhã. Depois!"
                print("Clipboard counter unchanged during the AX call:", clipboardUnchanged)
            case .failed, .invalid: done = true
            default: break
            }
        }
        flow.warmUp()
        while !done && ProcessInfo.processInfo.systemUptime - start < 65 {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        guard success else {
            child.terminate()
            flow.stop()
            exit(1)
        }
        print("PASS  Fn simulation + real MLX + cross-process Accessibility replacement")
    }
}
