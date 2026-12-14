import SwiftUI
import Carbon

private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Paint.panel),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .aqua)
        animationBehavior = .none
        title = "Nekoe"
    }
}

@MainActor
private final class Desktop: NSObject, NSApplicationDelegate {
    private let state = State()
    private let meter = MeterWindow()
    private let panel = MenuPanel()
    private var item: NSStatusItem?
    private var outside: Any?
    private var isClosing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let buttonItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength + 3)
        item = buttonItem
        if let button = buttonItem.button {
            button.toolTip = "Nekoe"
            button.setAccessibilityLabel("Nekoe")
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateIcon()
        state.showPanel = { [weak self] onboarding in self?.show(center: onboarding) }
        state.hidePanel = { [weak self] in self?.hide() }
        state.showMeter = { [weak self] visible in
            guard let self else { return }
            if visible {
                if self.meter.contentView == nil {
                    self.meter.contentView = NSHostingView(rootView: MeterContent(meter: self.state.meter, state: self.state))
                }
                self.meter.present()
            } else {
                self.meter.orderOut(nil)
            }
            self.updateIcon()
        }
        panel.dismiss = { [weak self] in self?.hide() }
        state.quit = { [weak self] in self?.terminate() }
        state.start()
        #if DEBUG
        // Show the controls in the development build even after onboarding.
        if !panel.isVisible { show(center: true) }
        if CommandLine.arguments.contains("--probe") { debugProbe() }
        #endif
    }

    private func updateIcon() {
        let mood: Mascot.Mood
        switch state.meter.stage {
        case .listening: mood = .speaking
        case .sent: mood = .happy
        default: mood = .resting
        }
        let face = Mascot.face(mood, 0)
        let image = NSImage(cgImage: face, size: NSSize(width: 21, height: 16))
        image.isTemplate = false
        item?.button?.image = image
    }

    @objc private func togglePanel() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            state.leaveDetail()
            state.page = .settings
            show(center: false)
        } else if panel.isVisible {
            hide()
        } else {
            state.page = .home
            show(center: false)
        }
    }

    private func show(center: Bool) {
        guard !isClosing else { return }
        let bar = item?.button?.window
        let screen = center ? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } :
            bar?.screen
        guard let frame = (screen ?? NSScreen.main)?.visibleFrame else { return }
        state.watchPermissions(true)
        if panel.contentView == nil {
            panel.contentView = NSHostingView(rootView: PanelContent(state: state))
        }
        let size = Paint.panel
        let anchor = center ? frame.midX : (bar?.frame.midX ?? frame.midX)
        let x = min(max(frame.minX + 6, anchor - size.width / 2), frame.maxX - size.width - 6)
        let y = center ? frame.midY - size.height / 2 : frame.maxY - size.height - 6
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: max(frame.minY, y.rounded())))
        panel.orderFrontRegardless()
        #if DEBUG
        if CommandLine.arguments.contains("--probe") { return }
        #endif
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                guard let self else { return }
                self.hide()
            }
        }
    }

    private func hide() {
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        panel.contentView = nil // Detach TimelineView while the status panel is closed.
        state.leaveDetail()
        state.watchPermissions(false)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show(center: true)
        return true
    }

    private func tearDown() {
        guard !isClosing else { return }
        isClosing = true
        hide()
        meter.orderOut(nil)
        state.stop()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    @objc private func terminate() {
        tearDown()
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) { tearDown() }

    #if DEBUG
    // Uses only a synthetic sentence and the app's own Carbon event target.
    // No system key events, microphone or external fields are involved.
    private func debugProbe() {
        guard state.access.canQuit, panel.isVisible else { exit(13) }
        print("Menu visible. ⌘J registered. mic=\(state.access.mic) accessibility=\(state.access.accessibility) trigger=\(state.access.keys)")
        fflush(stdout)
        state.trySample()
        let deadline = Date().addingTimeInterval(60)
        var ticks = 0
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                ticks += 1
                if ticks % 20 == 0 {
                    print("Example state:", self.state.page, self.state.ready, self.state.exampleAudio != nil, self.state.problem ?? "OK")
                    fflush(stdout)
                }
                guard let text = self.state.example?.text else {
                    if Date() > deadline || self.state.sampleFailed || self.state.problem != nil {
                        print("Example failed", self.state.page, self.state.ready, self.state.sampleFailed, self.state.problem ?? "timeout")
                        self.tearDown()
                        exit(14)
                    }
                    return
                }
                timer.invalidate()
                print("Example:", text)
                self.hide()
                self.show(center: false)
                var id = EventHotKeyID(signature: 0x4e454b4f, id: 1)
                var event: EventRef?
                guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed),
                                  GetCurrentEventTime(), 0, &event) == noErr, let event else { exit(15) }
                defer { ReleaseEvent(event) }
                let status = SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
                guard status == noErr, SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr
                else { exit(16) }
                print("Accepted app-local ⌘J event")
                fflush(stdout)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(17) }
            }
        }
    }
    #endif
}

@main
enum Nekoe {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               $0.processIdentifier != getpid() && !$0.isTerminated
           }) { return }
        let delegate = Desktop()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
