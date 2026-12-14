import SwiftUI

// Capture the actual SwiftUI surfaces. No screen recording permission and no
// desktop screenshot. The only audio is the fixed sample rendered by macOS.
@main @MainActor
struct Render {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        signal(SIGPIPE, SIG_IGN)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let domain = "nekoe.renders.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let bridge = LocalEngine(folder: URL(fileURLWithPath: "Engine"))
        defer { bridge.stop() }
        let state = State(preferences: prefs, engine: bridge)
        state.frozenFrame = 3
        state.english = false
        state.ready = true
        func capture<V: View>(_ view: V, _ name: String) throws {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let img = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
            else { fatalError("Rendering failed") }
            try png.write(to: output.appendingPathComponent(name + ".png"))
        }
        let panel = PanelContent(state: state)
        try capture(panel, "setup")
        state.access = Access(mic: true, accessibility: true, keys: true)
        try capture(panel, "home")
        state.english = true
        try capture(panel, "home-en")
        state.english = false
        state.page = .settings
        try capture(panel, "settings")
        state.page = .home
        let overlay = MeterWindow()
        precondition(!overlay.canBecomeKey && !overlay.canBecomeMain && !overlay.acceptsFirstResponder &&
                     overlay.ignoresMouseEvents && overlay.styleMask.contains(.nonactivatingPanel))
        let meter = state.meter
        meter.bars = [0.06, 0.18, 0.35, 0.52, 0.25, 0.38, 0.42, 0.14, 0.09, 0.19, 0.46, 0.7, 0.95,
                      0.65, 0.49, 0.52, 0.32, 0.15, 0.24, 0.57, 0.72, 0.36, 0.23, 0.05, 0.09]
        meter.stage = .listening
        meter.seconds = 4
        meter.caption = "Se tiver vaga, reserva para terça, perdão, quinta de manhã."
        let hud = MeterContent(meter: meter, state: state)
        try capture(hud, "listening")
        meter.stage = .editing
        try capture(hud, "editing")
        meter.stage = .sent
        try capture(hud, "done")
        meter.stage = .hidden
        state.ready = false
        bridge.load()
        for english in [false,true] {
            state.english = english
            state.trySample()
            let until = Date().addingTimeInterval(65)
            while state.example == nil && state.problem == nil && !state.sampleFailed && Date() < until {
                _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
            }
            guard let result = state.example, let text = result.text, !text.isEmpty else {
                print("Sample failure", state.problem ?? "unavailable")
                bridge.stop()
                exit(1)
            }
            print(result.raw!, "→", text)
            try capture(panel, english ? "example-en" : "example")
            state.leaveDetail()
        }
        print("PASS snapshots and real examples")
    }
}
