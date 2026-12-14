import AppKit
@preconcurrency import ApplicationServices
import Carbon

// Workspace events drive cancellation. The session snapshot is also
// checked synchronously at the press and write boundaries in case sleep
// or the lock screen wins a race with an inference notification.
enum DesktopSession {
    static func available(_ values: [String: Any]?) -> Bool {
        guard let values, values[kCGSessionOnConsoleKey] as? Bool == true else { return false }
        return values["CGSSessionScreenIsLocked"] as? Bool != true
    }

    static var unlocked: Bool {
        available(CGSessionCopyCurrentDictionary() as? [String: Any])
    }
}

enum InsertionIssue: Error, Equatable {
    case permission, missing, protectedField, unsupported, changed, unconfirmed
}

/// Resolve the destination when the final text is ready. Never activate a window,
/// set AXValue, read the entire document, press Return, or touch the pasteboard.
@MainActor
final class Insertion {
    private let frontmostPID: () -> pid_t?
    init() { frontmostPID = { NSWorkspace.shared.frontmostApplication?.processIdentifier } }
    #if FIELD_PROBE
    // The isolated test build can target only its own disposable child.
    init(fixture: Process) {
        frontmostPID = { fixture.isRunning ? fixture.processIdentifier : nil }
    }
    #endif

    static var trusted: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Electron may need a moment to expose its accessibility tree. This runtime
    /// hint does not remember a target or change macOS permission settings.
    func prepare() {
        guard Self.trusted, DesktopSession.unlocked, !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid(),
              let bundle = app.bundleURL,
              FileManager.default.fileExists(
                atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path
              ) else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.08)
        let hint = "AXManualAccessibility"
        if (try? Self.read(element, hint) as? Bool) != true {
            _ = AXUIElementSetAttributeValue(element, hint as CFString, kCFBooleanTrue)
        }
    }

    func insert(_ text: String, format: Bool) throws {
        guard Self.trusted else { throw InsertionIssue.permission }
        guard DesktopSession.unlocked, !IsSecureEventInputEnabled() else { throw InsertionIssue.protectedField }
        guard let pid = frontmostPID(),
              pid != getpid(), pid > 0 else { throw InsertionIssue.missing }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let field = try self.focused(app, pid) else { throw InsertionIssue.missing }
        AXUIElementSetMessagingTimeout(field, 0.12)

        let role = try Self.read(field, kAXRoleAttribute) as? String
        let setter = try Self.settable(field, kAXSelectedTextAttribute)
        let editable = try Self.flag(field, "AXEditable")
        let webEditor = try Self.read(field, kAXEditableAncestorAttribute)
            .map { CFGetTypeID($0) == AXUIElementGetTypeID() && CFEqual($0, field) } ?? false
        let canType = try setter || editable == true || Self.settable(field, kAXValueAttribute)
            || (webEditor && Self.settable(field, kAXSelectedTextRangeAttribute))
        try Self.check(
            role: role, subrole: try Self.read(field, kAXSubroleAttribute) as? String,
            inputType: try Self.read(field, "AXDOMInputType") as? String,
            protected: try Self.flag(field, "AXProtectedContent"),
            enabled: try Self.flag(field, kAXEnabledAttribute),
            editable: editable ?? (webEditor ? true : nil),
            readOnly: try Self.flag(field, "AXReadOnly"), writable: canType
        )
        guard try Self.flag(field, kAXFocusedAttribute) != false else { throw InsertionIssue.changed }
        if let ranges = try Self.read(field, kAXSelectedTextRangesAttribute) as? [Any], ranges.count > 1 {
            throw InsertionIssue.unsupported
        }
        let selection = try Self.range(field)
        let count = try Self.read(field, kAXNumberOfCharactersAttribute) as? Int
        guard let selection, count.map({ NSMaxRange(selection) <= $0 }) ?? true else {
            throw InsertionIssue.unsupported
        }
        let before = format ? Self.neighbor(field, selection.location, left: true, count: count) : nil
        let after = format ? Self.neighbor(field, NSMaxRange(selection), left: false, count: count) : nil
        let message = try Self.message(text, before: before, after: after)
        let stillFocused = {
            try self.focused(app, pid).map { CFEqual($0, field) } == true
        }
        let length = { try Self.read(field, kAXNumberOfCharactersAttribute) as? Int }
        // Web controls may advertise a setter without dispatching an input
        // event to the page. Choose the path once, before attempting any write.
        if setter && !webEditor {
            try Self.replace(message, selection: selection, count: count,
                focused: stillFocused, range: { try Self.range(field) },
                write: { value in
                    AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString,
                                                 value as CFString) == .success
                },
                length: length)
        } else {
            guard CGPreflightPostEventAccess() else { throw InsertionIssue.permission }
            let packets = try Self.events(message)
            guard try Self.range(field) == selection, try length() == count else {
                throw InsertionIssue.changed
            }
            try Self.send(packets, focused: stillFocused) { $0.postToPid(pid) }
        }
    }

    // MARK: - Delivery

    /// A timeout can mean that the edit already landed. Never send again.
    static func replace(_ text: String, selection: NSRange, count: Int?,
                        focused: () throws -> Bool, range: () throws -> NSRange?,
                        write: (String) -> Bool, length: () throws -> Int?) throws {
        guard try range() == selection, try length() == count, try focused() else {
            throw InsertionIssue.changed
        }
        guard write(text) else { throw InsertionIssue.unconfirmed }
        do {
            guard try focused(), let newRange = try range() else { throw InsertionIssue.unconfirmed }
            let end = selection.location + text.utf16.count
            guard newRange != selection, NSMaxRange(newRange) == end,
                  newRange.length == 0 || newRange.location == selection.location else {
                throw InsertionIssue.unconfirmed
            }
            if let count, try length() != count - selection.length + text.utf16.count {
                throw InsertionIssue.unconfirmed
            }
        } catch { throw InsertionIssue.unconfirmed }
    }

    /// Some web/electron fields expose selection but no AXSelectedText setter.
    /// Group whole graphemes into <=20 UTF-16 units for Quartz event transport.
    static func events(_ text: String) throws -> [(CGEvent, CGEvent)] {
        guard let source = CGEventSource(stateID: .privateState) else { throw InsertionIssue.unsupported }
        var packets: [(CGEvent, CGEvent)] = []
        var buffer = [UInt16]()
        func flush() throws {
            guard !buffer.isEmpty else { return }
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                throw InsertionIssue.unsupported
            }
            for event in [down, up] {
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer)
            }
            packets.append((down, up))
            buffer.removeAll(keepingCapacity: true)
        }
        for grapheme in text {
            let units = String(grapheme.isNewline || grapheme == "\t" ? " " : grapheme).utf16
            guard units.count <= 20 else { throw InsertionIssue.unsupported }
            if buffer.count + units.count > 20 { try flush() }
            buffer.append(contentsOf: units)
        }
        try flush()
        return packets
    }

    static func send(_ packets: [(CGEvent, CGEvent)], focused: () throws -> Bool,
                     modifiers: () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) },
                     post: (CGEvent) -> Void) throws {
        for (index, pair) in packets.enumerated() {
            do {
                guard try focused(),
                      modifiers().intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
                else { throw InsertionIssue.changed }
            } catch {
                if index > 0 { throw InsertionIssue.unconfirmed }
                throw error
            }
            post(pair.0)
            post(pair.1)
        }
    }

    // MARK: - Field policy and local spacing

    static func check(role: String?, subrole: String?, inputType: String?, protected: Bool?,
                      enabled: Bool?, editable: Bool?, readOnly: Bool?, writable: Bool) throws {
        let labels = [role, subrole, inputType].compactMap { $0?.lowercased() }
        guard protected != true, !labels.contains(where: {
            $0.contains("secure") || $0.contains("password") || $0.contains("protected")
        }) else { throw InsertionIssue.protectedField }
        let text = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role ?? "")
        let web = (role == "AXWebArea" || role == kAXGroupRole) && editable == true
        guard text || web else { throw InsertionIssue.missing }
        guard enabled != false, editable != false, readOnly != true, writable else {
            throw InsertionIssue.unsupported
        }
    }

    static func message(_ text: String, before: Character?, after: Character?) throws -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result.utf16.count <= 16_384,
              !result.unicodeScalars.contains(where: {
                ($0.properties.generalCategory == .control && !"\t\n\r".unicodeScalars.contains($0))
                    || (0xF700...0xF8FF).contains($0.value)
              }) else { throw InsertionIssue.unsupported }
        let closer = ".,;:!?…)]}»”’"
        let opener = "([{«“‘"
        let joiner = "-‐_/\\@#'’"
        func needsSpace(_ l: Character, _ r: Character) -> Bool {
            !l.isWhitespace && !r.isWhitespace && !opener.contains(l) && !closer.contains(r)
                && !joiner.contains(l) && !joiner.contains(r)
        }
        if let after, result.count > 1, result.last == after, ".,;:!?".contains(after) {
            result.removeLast()
        }
        if let before, let first = result.first, needsSpace(before, first) { result = " " + result }
        if let after, let last = result.last, needsSpace(last, after) { result += " " }
        return result
    }

    // MARK: - Bounded accessibility reads

    private static func read(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, attribute as CFString, &value) {
        case .success: return value
        case .attributeUnsupported, .noValue, .notImplemented: return nil
        case .apiDisabled: throw InsertionIssue.permission
        default: throw InsertionIssue.unsupported
        }
    }

    private static func flag(_ element: AXUIElement, _ attribute: String) throws -> Bool? {
        guard let raw = try read(element, attribute) else { return nil }
        guard CFGetTypeID(raw) == CFBooleanGetTypeID() else { throw InsertionIssue.unsupported }
        return raw as? Bool
    }

    private static func settable(_ element: AXUIElement, _ name: String) throws -> Bool {
        var yes = DarwinBoolean(false)
        switch AXUIElementIsAttributeSettable(element, name as CFString, &yes) {
        case .success: return yes.boolValue
        case .attributeUnsupported, .notImplemented: return false
        case .apiDisabled: throw InsertionIssue.permission
        default: throw InsertionIssue.unsupported
        }
    }

    private func focused(_ app: AXUIElement, _ pid: pid_t) throws -> AXUIElement? {
        guard DesktopSession.unlocked, !IsSecureEventInputEnabled() else { throw InsertionIssue.protectedField }
        guard frontmostPID() == pid,
              let raw = try Self.read(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid else { return nil }
        return field
    }

    private static func range(_ field: AXUIElement) throws -> NSRange? {
        guard let raw = try read(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range),
              range.location >= 0, range.location <= Int(Int32.max),
              range.length >= 0, range.length <= Int(Int32.max) - range.location
        else { throw InsertionIssue.unsupported }
        return NSRange(location: range.location, length: range.length)
    }

    /// Eight UTF-16 units on either side, excluding the selection. Unknown is
    /// preferable to fetching an entire document or guessing where a space goes.
    private static func neighbor(_ field: AXUIElement, _ edge: Int, left: Bool, count: Int?) -> Character? {
        let n = left ? min(8, edge) : count.map { min(8, $0 - edge) } ?? 1
        guard n > 0 else { return nil }
        var slice = CFRange(location: left ? edge - n : edge, length: n)
        guard let parameter = AXValueCreate(.cfRange, &slice) else { return nil }
        var raw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            field, kAXStringForRangeParameterizedAttribute as CFString, parameter, &raw
        ) == .success, let value = raw as? String, value.utf16.count == n else { return nil }
        let character = left ? value.last : value.first
        return character == "\u{FFFD}" ? nil : character
    }
}
