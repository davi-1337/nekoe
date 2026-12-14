import AppKit
import AVFoundation
import SwiftUI
import Carbon

enum Page { case home, settings, sample, recent }
enum Stage: Equatable { case hidden, listening, transcribing, editing, sent, tip(String) }
enum Resource { case mic, access, keys }

struct Access: Equatable {
    var mic = false
    var accessibility = false
    var keys = false
    var canQuit = true
    var canSettings = true
    var ready: Bool { mic && accessibility && keys }
}

/// Meter changes should never redraw the preferences panel.
@MainActor
final class Meter: ObservableObject {
    @Published var bars = [Float](repeating: 0.015, count: 25)
    @Published var seconds = 0
    @Published var caption = ""
    @Published var stage: Stage = .hidden
    func tick(_ level: Float) {
        var copy = bars
        copy.removeFirst()
        copy.append(max(0.015, min(1, level)))
        bars = copy
    }
    func reset() {
        bars = [Float](repeating: 0.015, count: 25)
        seconds = 0
        caption = ""
    }
}

@MainActor
final class State: ObservableObject {
    private let preferences: UserDefaults
    private let flow: Dictation
    private let microphone = Microphone()
    private let keys = Hotkeys()
    private let insertion = Insertion()
    let meter = Meter()

    @Published var english: Bool { didSet { preferences.set(english, forKey: "english") } }
    @Published var language: SpokenLanguage {
        didSet { preferences.set(language.rawValue, forKey: "language") }
    }
    @Published var trigger: Trigger {
        didSet {
            preferences.set(trigger.rawValue, forKey: "trigger")
            if launched { bindKeys() }
        }
    }
    @Published var edit: Bool { didSet { preferences.set(edit, forKey: "edit") } }
    @Published var live: Bool { didSet { preferences.set(live, forKey: "live") } }
    @Published var animate: Bool { didSet { preferences.set(animate, forKey: "animate") } }
    @Published var access = Access()
    @Published var page: Page = .home
    @Published var ready = false
    @Published var problem: String?
    @Published var last: Response?
    @Published var example: Response?
    @Published var exampleAudio: Data?
    @Published var sampleFailed = false
    @Published var copied = false
    @Published var recovery: InsertionIssue?
    @Published var opening: Resource?
    @Published var frozenFrame: Int?
    var showPanel: ((Bool) -> Void)?
    var hidePanel: (() -> Void)?
    var showMeter: ((Bool) -> Void)?
    var quit: (() -> Void)?

    private var player: AVAudioPlayer?
    private var generation = UUID()
    private var capturedAt = 0.0
    private var nextPreview = 0.0
    private var lastTick = 0.0
    private var clock: Timer?
    private var refresh: Timer?
    private var toast: DispatchWorkItem?
    private var expiry: DispatchWorkItem?
    private var launched = false
    private var boundTrust = false
    private var tried = Set<String>()
    private var observers = [NSObjectProtocol]()
    private var distributedObservers = [NSObjectProtocol]()

    init(preferences: UserDefaults = .standard, engine: EngineChannel? = nil) {
        self.preferences = preferences
        let locale = Locale.preferredLanguages.first ?? "pt"
        english = preferences.object(forKey: "english") as? Bool ?? !locale.hasPrefix("pt")
        language = SpokenLanguage(rawValue: preferences.string(forKey: "language") ?? "") ?? .auto
        trigger = Trigger(rawValue: preferences.string(forKey: "trigger") ?? "") ?? .function
        edit = preferences.object(forKey: "edit") as? Bool ?? true
        live = preferences.object(forKey: "live") as? Bool ?? true
        animate = preferences.object(forKey: "animate") as? Bool ?? true
        flow = Dictation(engine: engine ?? LocalEngine())
        flow.onEvent = { [weak self] in self?.handle($0) }
    }

    func l(_ pt: String, _ en: String) -> String { english ? en : pt }

    func label(_ value: Trigger) -> String {
        switch value {
        case .function: return "fn"
        case .rightOption: return l("⌥ direita", "Right ⌥")
        case .chord: return l("⌃ ⌥ Espaço", "⌃ ⌥ Space")
        }
    }

    func label(_ value: SpokenLanguage) -> String {
        switch value {
        case .auto: return l("Automático", "Automatic")
        case .pt: return "Português"
        case .en: return "English"
        }
    }

    func start() {
        launched = true
        bindKeys()
        reload()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend() }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            })
        }
        let notifications = DistributedNotificationCenter.default()
        for locked in [true, false] {
            let event = Notification.Name(locked ? "com.apple.screenIsLocked" : "com.apple.screenIsUnlocked")
            distributedObservers.append(notifications.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if locked { self?.suspend() } else { self?.resume() }
                }
            })
        }
        if !access.ready || !access.canQuit { showPanel?(true) }
    }

    private func suspend() {
        cancel()
        forget()
    }

    private func resume() {
        guard launched, !flow.working, DesktopSession.unlocked else { return }
        bindKeys()
    }

    func reload() {
        cancel()
        ready = false
        problem = nil
        flow.warmUp()
    }

    func stop() {
        launched = false
        refresh?.invalidate()
        keys.stop()
        cancel()
        forget()
        flow.stop()
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
        observers.removeAll()
        for observer in distributedObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        distributedObservers.removeAll()
    }

    private func bindKeys() {
        boundTrust = Hotkeys.trusted
        keys.start(trigger: trigger) { [weak self] in self?.action($0) }
        refreshPermissions(rebind: false)
    }

    func refreshPermissions(rebind: Bool = true) {
        guard launched else { return }
        if rebind && !flow.working && (boundTrust != Hotkeys.trusted ||
            (access.accessibility != Insertion.trusted && Insertion.trusted)) {
            bindKeys()
            return
        }
        let current = Access(mic: Microphone.authorized, accessibility: Insertion.trusted,
                             keys: !keys.unavailable.contains(.press),
                             canQuit: !keys.unavailable.contains(.quit),
                             canSettings: !keys.unavailable.contains(.settings))
        if current != access {
            access = current
            if current.ready { opening = nil }
        }
    }

    func watchPermissions(_ visible: Bool) {
        refresh?.invalidate()
        refresh = nil
        if visible || opening != nil {
            refreshPermissions()
            refresh = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.refreshPermissions()
                    if !visible && self.opening == nil { timer.invalidate() }
                }
            }
            refresh?.tolerance = 0.15
        }
    }

    func allow(_ kind: Resource) {
        opening = kind
        let item: String
        switch kind {
        case .mic:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Microphone.requestAccess { [weak self] in self?.refreshPermissions() }
                return
            }
            item = "Microphone"
        case .access:
            item = "Accessibility"
            if tried.insert(item).inserted { Insertion.requestAccess(); return }
        case .keys:
            item = "ListenEvent"
            if tried.insert(item).inserted {
                Hotkeys.requestAccess()
                bindKeys()
                return
            }
        }
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_\(item)"
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    func action(_ action: KeyAction) {
        switch action {
        case .quit: quit?()
        case .settings: cancel(); page = .settings; showPanel?(true)
        case .cancel:
            if flow.working || meter.stage != .hidden || page == .sample { cancel() }
        case .press: begin()
        case .release: release()
        }
    }

    private func begin() {
        guard DesktopSession.unlocked else { suspend(); return }
        if page == .sample { leaveDetail() }
        refreshPermissions()
        guard problem == nil else { page = .home; showPanel?(true); return }
        guard access.ready else { page = .home; showPanel?(true); return }
        guard !IsSecureEventInputEnabled() else {
            tip(l("Campo protegido", "Protected field"))
            return
        }
        guard flow.start(language, edit: edit) else { return }
        hidePanel?()
        meter.reset()
        capturedAt = ProcessInfo.processInfo.systemUptime
        lastTick = 0
        nextPreview = 1.25
        do {
            try microphone.start(level: { [weak self] level in
                guard let self, self.flow.listening else { return }
                let t = ProcessInfo.processInfo.systemUptime
                if t - self.lastTick >= 0.035 {
                    self.lastTick = t
                    self.meter.tick(level)
                }
            }, failure: { [weak self] in self?.captureFailed() })
        } catch { captureFailed(); return }
        change(.listening)
        insertion.prepare()
        let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateRecording() }
        }
        clock = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateRecording() {
        guard flow.listening else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - capturedAt
        if Int(elapsed) != meter.seconds {
            guard DesktopSession.unlocked else { suspend(); return }
            meter.seconds = Int(elapsed)
        }
        if elapsed >= 90 { release(); return }
        if live, elapsed >= nextPreview, flow.acceptsPreview {
            // Limit the work of speculative requests. The release always
            // submits all the audio from the beginning, exactly once.
            let audio = microphone.snapshot()
            flow.preview(Data(audio.suffix(9 * 32_000)))
            nextPreview = elapsed + 1.4
        }
    }

    private func release() {
        guard flow.listening else { return }
        clock?.invalidate()
        clock = nil
        let pcm = microphone.stop()
        change(.transcribing)
        flow.release(Data(pcm.prefix(90 * 32_000)))
    }

    private func captureFailed() {
        cancel()
        tip(l("Confira o microfone", "Check your microphone"))
    }

    private func change(_ stage: Stage) {
        toast?.cancel()
        meter.stage = stage
        showMeter?(stage != .hidden)
    }

    private func tip(_ message: String) { flash(.tip(message), seconds: 2.9) }

    private func flash(_ stage: Stage, seconds: Double = 0.55) {
        change(stage)
        let work = DispatchWorkItem { [weak self] in
            self?.meter.reset()
            self?.change(.hidden)
        }
        toast = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func cancel() {
        clock?.invalidate()
        clock = nil
        generation = UUID()
        microphone.cancel()
        flow.cancel()
        player?.stop()
        player = nil
        if page == .sample { page = .home }
        meter.reset()
        change(.hidden)
    }

    private func handle(_ event: Dictation.Event) {
        switch event {
        case .ready: ready = true
        case .failed(let code):
            cancel()
            ready = false
            problem = code
            if launched { showPanel?(true) }
        case .partial(let phrase):
            if live { meter.caption = String(phrase.suffix(110)) }
        case .editing(let text, let sample):
            if !sample && !flow.listening {
                if live { meter.caption = String(text.suffix(110)) }
                change(.editing)
            }
        case .invalid(let sample):
            if sample { sampleFailed = true }
            else if !flow.working { tip(l("Não ouvi sua voz", "No speech detected")) }
        case .finished(let reply, let sample):
            if sample {
                if page == .sample { example = reply }
            } else {
                deliver(reply)
            }
        }
    }

    private func deliver(_ result: Response) {
        guard DesktopSession.unlocked else { suspend(); return }
        guard let text = result.text else { return }
        recovery = nil
        do {
            try insertion.insert(text, format: true)
        } catch {
            recovery = (error as? InsertionIssue) ?? .unconfirmed
        }
        let issue = recovery
        if issue != .protectedField { remember(result) }
        else { forget() }
        guard !flow.listening else { return }
        if flow.pending {
            meter.caption = ""
            change(.transcribing)
            return
        }
        meter.caption = ""
        switch issue {
        case nil: flash(.sent)
        case .protectedField: tip(l("Campo protegido", "Protected field"))
        case .unconfirmed: tip(l("Confira o texto ou abra o gato no menu", "Check the text or open Nekoe"))
        default: tip(l("Abra o gato no menu para copiar", "Open Nekoe to copy your text"))
        }
    }

    private func remember(_ result: Response) {
        expiry?.cancel()
        last = result
        let work = DispatchWorkItem { [weak self] in self?.forget() }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: work)
    }

    func forget() {
        expiry?.cancel()
        last = nil
        recovery = nil
        copied = false
        if page == .recent { page = .home }
    }

    func trySample() {
        guard !flow.working else { return }
        player?.stop()
        page = .sample
        example = nil
        exampleAudio = nil
        sampleFailed = false
        copied = false
        generation = UUID()
        let token = generation
        let useEnglish = language == .en || language == .auto && english
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let clip = try? Sample.make(english: useEnglish)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.page == .sample, self.generation == token else { return }
                guard let clip else { self.sampleFailed = true; return }
                self.exampleAudio = clip.wav
                self.flow.example(clip.pcm, language: self.language, edit: self.edit)
            }
        }
    }

    func listen() {
        guard let data = exampleAudio else { return }
        player = try? AVAudioPlayer(data: data)
        player?.play()
    }

    func leaveDetail() {
        if page == .sample {
            generation = UUID()
            player?.stop()
            player = nil
            if flow.sampling { flow.cancel() }
            exampleAudio = nil
            example = nil
        }
        page = .home
        copied = false
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.copied = false }
    }
}
