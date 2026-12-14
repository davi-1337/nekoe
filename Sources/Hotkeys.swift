import AppKit
import Carbon

enum Trigger: String, CaseIterable { case function, rightOption, chord }
enum KeyAction: Equatable { case press, release, cancel, settings, quit }

/// Only a transition of the requested physical key can start dictation.
/// Arrow and function keys also carry .maskSecondaryFn on macOS.
struct HoldGesture {
    let trigger: Trigger
    private(set) var held = false
    private var blocked = false
    private var positiveSamples = 0
    private var absentSince: TimeInterval?

    init(_ trigger: Trigger) { self.trigger = trigger }

    var key: CGKeyCode {
        switch trigger {
        case .function: return CGKeyCode(kVK_Function)
        case .rightOption: return CGKeyCode(kVK_RightOption)
        case .chord: return CGKeyCode(kVK_Space)
        }
    }

    mutating func edge(_ down: Bool) -> KeyAction? {
        if !down { blocked = false }
        guard !blocked, down != held else { return nil }
        held = down
        positiveSamples = 0
        absentSince = nil
        return down ? .press : .release
    }

    mutating func interrupt() -> KeyAction? {
        guard held else { return nil }
        held = false
        blocked = true
        return .cancel
    }

    mutating func flags(_ code: Int, _ modifiers: CGEventFlags) -> KeyAction? {
        let primary = modifiers.intersection([.maskShift, .maskControl, .maskCommand, .maskAlternate])
        let fn = modifiers.contains(.maskSecondaryFn)
        switch trigger {
        case .function:
            if code == kVK_Function {
                if !fn { return edge(false) }
                if primary.isEmpty { return edge(true) }
                blocked = true
            }
            if !primary.isEmpty { return interrupt() }
        case .rightOption:
            if code == kVK_RightOption {
                if !primary.contains(.maskAlternate) { return edge(false) }
                let left = modifiers.rawValue & UInt64(NX_DEVICELALTKEYMASK) != 0
                if primary == .maskAlternate && !fn && !left { return edge(true) }
                blocked = true
                return interrupt()
            }
            if code == kVK_Option && !primary.contains(.maskAlternate) { return edge(false) }
            if primary != .maskAlternate || fn || code == kVK_Option { return interrupt() }
        case .chord:
            if !primary.isSuperset(of: [.maskControl, .maskAlternate]) { return edge(false) }
            if primary != [.maskControl, .maskAlternate] || fn { return interrupt() }
        }
        return nil
    }

    mutating func keyDown(_ code: Int, repeated: Bool) -> KeyAction? {
        guard !repeated else { return nil }
        if code == kVK_Escape {
            _ = interrupt()
            return .cancel  // Esc also cancels a pending final after release.
        }
        if trigger == .chord && code == kVK_Space { return nil }
        return interrupt()
    }

    /// Some keyboards never expose Fn in the HID state table. A missing bit
    /// on those machines is inconclusive, even for a long stretch of silence.
    /// Require an independent hardware transition that did not reach our
    /// tap. Snapshots alone must never end a hold, even after multiple seconds.
    mutating func sample(physical: Bool, modifier: Bool, missed: Bool, now: TimeInterval) -> KeyAction? {
        guard held || blocked else { return nil }
        if physical || modifier { positiveSamples += 1 }
        if physical || modifier || !missed {
            absentSince = nil
        } else if positiveSamples >= 2 {
            if let absentSince, now - absentSince >= 0.45 { return edge(false) }
            if absentSince == nil { absentSince = now }
        }
        return nil
    }

    var needsSamples: Bool { held || (blocked && positiveSamples >= 2) }
}

private let signature: OSType = 0x4e454b4f // NEKO
private enum Shortcut: UInt32 { case quit = 1, preferences, hold }

private func carbonKey(_ next: EventHandlerCallRef?, _ event: EventRef?,
                       _ context: UnsafeMutableRawPointer?) -> OSStatus {
    guard let context, let event else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                   EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard status == noErr, key.signature == signature,
          let command = Shortcut(rawValue: key.id) else { return OSStatus(eventNotHandledErr) }
    let owner = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
    let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    MainActor.assumeIsolated { owner.command(command, down: down) }
    return noErr
}

private func listen(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                    _ context: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let context {
        let owner = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
        // Pass only virtual key codes, modifiers and the auto-repeat bit.
        let keyboard = type == .flagsChanged || type == .keyDown || type == .keyUp
        let code = keyboard ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : -1
        let flags = type == .flagsChanged ? event.flags : []
        let repeated = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        MainActor.assumeIsolated { owner.observe(type, code, flags, repeated) }
    }
    return Unmanaged.passUnretained(event)
}

@MainActor
final class Hotkeys {
    static var trusted: Bool { CGPreflightListenEventAccess() || AXIsProcessTrusted() }
    static func requestAccess() { _ = CGRequestListenEventAccess() }

    private(set) var unavailable: [KeyAction] = []
    private var gesture = HoldGesture(.function)
    private var onEvent: ((KeyAction) -> Void)?
    private var generation = 0
    private var deliveredPress = false
    private var registrations: [EventHotKeyRef] = []
    private var active = Set<Shortcut>()
    private var handler: EventHandlerRef?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var watchdog: Timer?
    private var lastTransition: UInt32 = 0
    private var transitionType: CGEventType { gesture.trigger == .chord ? .keyUp : .flagsChanged }
    private var transitions: UInt32 {
        CGEventSource.counterForEventType(.hidSystemState, eventType: transitionType)
    }

    isolated deinit { stop() }

    func start(trigger: Trigger, onEvent: @escaping (KeyAction) -> Void) {
        stop()
        self.onEvent = onEvent
        gesture = HoldGesture(trigger)
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Carbon reserves only these specific shortcuts, even before permission.
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: UInt32(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let installed = InstallEventHandler(GetApplicationEventTarget(), carbonKey, specs.count,
                                            &specs, context, &handler) == noErr
        func register(_ name: Shortcut, _ code: Int, _ mods: Int, _ action: KeyAction) {
            var ref: EventHotKeyRef?
            let key = EventHotKeyID(signature: signature, id: name.rawValue)
            guard installed, RegisterEventHotKey(UInt32(code), UInt32(mods), key,
                    GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref) == noErr,
                  let ref else {
                unavailable.append(action)
                return
            }
            registrations.append(ref)
        }
        register(.quit, kVK_ANSI_J, cmdKey, .quit)
        register(.preferences, kVK_ANSI_P, cmdKey | optionKey, .settings)
        if trigger == .chord { register(.hold, kVK_Space, controlKey | optionKey, .press) }

        let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        if Self.trusted, let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: listen, userInfo: context
        ), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) {
            self.tap = tap
            self.source = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            if trigger != .chord { unavailable.append(.press) }
            unavailable.append(.cancel)
        }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.reset() }
            })
        }
    }

    func stop() {
        generation &+= 1
        watchdog?.invalidate()
        watchdog = nil
        for key in registrations { UnregisterEventHotKey(key) }
        registrations.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        observers.removeAll()
        unavailable.removeAll()
        active.removeAll()
        let previous = onEvent
        onEvent = nil
        // A release might already have reached the tap but still be waiting
        // for the main queue. Never strand a live recorder across a restart.
        let recording = deliveredPress
        deliveredPress = false
        gesture = HoldGesture(gesture.trigger)
        if recording { previous?(.cancel) }
    }

    private func reset() {
        gesture = HoldGesture(gesture.trigger)
        active.removeAll()
        dispatch(.cancel)
    }

    private func dispatch(_ action: KeyAction?) {
        if gesture.needsSamples && tap != nil {
            if action == .press { lastTransition = transitions }
            if watchdog == nil {
                let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.sample() }
                }
                watchdog = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            watchdog?.invalidate()
            watchdog = nil
        }
        guard let action else { return }
        // Never start AVAudioEngine or perform accessibility work inside a tap.
        let current = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, current == self.generation else { return }
            if action == .press { self.deliveredPress = true }
            if action == .release || action == .cancel { self.deliveredPress = false }
            self.onEvent?(action)
        }
    }

    fileprivate func command(_ name: Shortcut, down: Bool) {
        if name == .hold {
            dispatch(gesture.edge(down))
        } else if !down {
            active.remove(name)
        } else if active.insert(name).inserted {
            dispatch(gesture.interrupt())
            dispatch(name == .quit ? .quit : .settings)
        }
    }

    fileprivate func observe(_ type: CGEventType, _ code: Int, _ flags: CGEventFlags, _ repeated: Bool) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if let tap, Self.trusted { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        if type == transitionType && gesture.needsSamples { lastTransition = transitions }
        switch type {
        case .flagsChanged:
            dispatch(gesture.flags(code, flags))
        case .keyDown where gesture.held || code == kVK_Escape:
            dispatch(gesture.keyDown(code, repeated: repeated))
        case .keyUp where code == Int(gesture.key):
            dispatch(gesture.edge(false))
        default: break
        }
    }

    private func sample() {
        guard Self.trusted, let tap, CGEvent.tapIsEnabled(tap: tap) else {
            reset()
            return
        }
        let flags = CGEventSource.flagsState(.hidSystemState)
        let modifier: Bool
        switch gesture.trigger {
        case .function: modifier = flags.contains(.maskSecondaryFn)
        case .rightOption: modifier = flags.contains(.maskAlternate)
        case .chord: modifier = false
        }
        let physical = CGEventSource.keyState(.hidSystemState, key: gesture.key)
        let missed = transitions != lastTransition
        dispatch(gesture.sample(physical: physical, modifier: modifier, missed: missed,
                                now: ProcessInfo.processInfo.systemUptime))
    }
}
