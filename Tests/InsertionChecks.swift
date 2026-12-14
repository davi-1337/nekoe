import AppKit

/// The real AppKit controls are never shown. Quartz events are decoded in
/// memory and sent directly to the test view, never posted to the session.
@main
@MainActor
struct InsertionChecks {
    static func blocked(_ expected: InsertionIssue, _ operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Expected \(expected)")
        } catch let issue as InsertionIssue {
            precondition(issue == expected, "Expected \(expected), got \(issue)")
        }
    }

    static func policy() throws {
        func check(_ role: String?, _ subrole: String? = nil, input: String? = nil,
                   protected: Bool? = nil, enabled: Bool? = true, editable: Bool? = nil,
                   readOnly: Bool? = nil, writable: Bool = true) throws {
            try Insertion.check(role: role, subrole: subrole, inputType: input, protected: protected,
                                enabled: enabled, editable: editable, readOnly: readOnly, writable: writable)
        }
        try check("AXTextField")
        try check("AXTextArea")
        try check("AXGroup", editable: true)
        try check("AXComboBox")
        try blocked(.missing) { try check("AXWebArea") }
        try blocked(.missing) { try check("AXButton") }
        try blocked(.unsupported) { try check("AXTextArea", editable: false) }
        try blocked(.unsupported) { try check("AXTextField", enabled: false) }
        try blocked(.unsupported) { try check("AXTextField", readOnly: true) }
        try blocked(.unsupported) { try check("AXTextField", writable: false) }
        try blocked(.protectedField) { try check("AXTextArea", protected: true) }
        try blocked(.protectedField) { try check("AXTextField", input: "PassWORD") }
        let secure = NSSecureTextField(frame: .zero)
        try blocked(.protectedField) {
            try check(secure.cell?.accessibilityRole()?.rawValue,
                      secure.cell?.accessibilitySubrole()?.rawValue)
        }
    }

    static func spacing() throws {
        let cases: [(String, Character?, Character?, String)] = [
            ("olá", nil, nil, "olá"),
            ("ok", ",", "t", " ok "),
            ("legal.", " ", ".", "legal"),
            ("teste", "(", ")", "teste"),
            ("vai", "\n", "?", "vai"),
            ("@dev", nil, nil, "@dev"),
            ("teste", "@", " ", "teste"),
            ("Olá", "🙂", "á", " Olá "),
            (", claro", "m", "!", ", claro"),
            ("$10.50", " ", nil, "$10.50"),
            ("  frase com\nlinhas\t ", nil, nil, "frase com\nlinhas")
        ]
        for (message, before, after, expected) in cases {
            let actual = try Insertion.message(message, before: before, after: after)
            precondition(actual == expected)
        }
        for input in [" ", "\0", "x\u{1b}y", "x\u{f701}y", String(repeating: "a", count: 16_385)] {
            try blocked(.unsupported) { _ = try Insertion.message(input, before: nil, after: nil) }
        }
    }

    static func direct(_ window: NSWindow, _ left: NSTextView, _ right: NSTextView) throws {
        left.string = "um"
        right.string = "👋🏽 Olá, segunda! 🚲"
        precondition(window.makeFirstResponder(left))
        precondition(window.makeFirstResponder(right))
        let selection = (right.string as NSString).range(of: "segunda")
        right.setSelectedRange(selection)
        var writes = 0
        var loseFocus = false
        var accepted = true
        func commit(_ newText: String, at oldSelection: NSRange) throws {
            try Insertion.replace(newText, selection: oldSelection, count: right.accessibilityNumberOfCharacters(),
                focused: { window.firstResponder === right },
                range: { right.accessibilitySelectedTextRange() },
                write: {
                    writes += 1
                    right.setAccessibilitySelectedText($0)
                    if loseFocus { precondition(window.makeFirstResponder(left)) }
                    return accepted
                },
                length: { right.accessibilityNumberOfCharacters() })
        }
        try blocked(.changed) { try commit("stale", at: .init(location: 0, length: 0)) }
        precondition(writes == 0)
        try commit("terça", at: selection)
        precondition(writes == 1 && left.string == "um" && right.string == "👋🏽 Olá, terça! 🚲")
        loseFocus = true
        try blocked(.unconfirmed) { try commit(" à tarde", at: right.selectedRange()) }
        precondition(writes == 2 && left.string == "um" && right.string == "👋🏽 Olá, terça à tarde! 🚲")
        try blocked(.changed) { try commit("wrong", at: right.selectedRange()) }
        precondition(writes == 2)
        precondition(window.makeFirstResponder(right))
        loseFocus = false
        accepted = false
        try blocked(.unconfirmed) { try commit(" mesmo", at: right.selectedRange()) }
        precondition(writes == 3 && right.string == "👋🏽 Olá, terça à tarde mesmo! 🚲")

        let sameSize = NSRange(location: 0, length: 3)
        try blocked(.unconfirmed) {
            try Insertion.replace("two", selection: sameSize, count: 3, focused: { true },
                range: { sameSize }, write: { _ in true }, length: { 3 })
        }
        try blocked(.changed) {
            try Insertion.replace("two", selection: sameSize, count: 3, focused: { true },
                range: { sameSize }, write: { _ in fatalError("Changed text") }, length: { 4 })
        }
    }

    static func typing(_ view: NSTextView) throws {
        let words = "A reunião 👨🏽‍💻 e a avaliação saíram às 15 horas. E\u{301} verdade!\nOk?"
        let packets = try Insertion.events(words)
        precondition(packets.count > 1)
        view.string = "A → B"
        view.setSelectedRange(NSRange(location: 2, length: 1))
        var keyUps = 0
        try Insertion.send(packets, focused: { true }, modifiers: { [] }) { event in
            guard event.type == .keyDown else { keyUps += 1; return }
            let data = event.data!
            let key = NSEvent(cgEvent: CGEvent(withDataAllocator: nil, data: data)!)!
            precondition(key.characters!.utf16.count <= 20)
            precondition(key.keyCode == 0 && !key.characters!.contains("\n"))
            view.interpretKeyEvents([key])
        }
        precondition(keyUps == packets.count)
        precondition(view.string == "A " + words.replacingOccurrences(of: "\n", with: " ") + " B")
        var events = 0
        try blocked(.changed) {
            try Insertion.send(packets, focused: { true }, modifiers: { .maskCommand }) { _ in events += 1 }
        }
        precondition(events == 0)
        try blocked(.unconfirmed) {
            try Insertion.send(packets, focused: { events == 0 }, modifiers: { [] }) { _ in events += 1 }
        }
        precondition(events == 2)
        let emoji = try Insertion.events(String(repeating: "x", count: 18) + "👩🏼‍🚀")
        precondition(emoji.count == 2)
        precondition(NSEvent(cgEvent: emoji[1].0)?.characters == "👩🏼‍🚀")
        try blocked(.unsupported) {
            _ = try Insertion.events("a" + String(repeating: "\u{301}", count: 24))
        }
    }

    static func main() throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)
        precondition(app.activationPolicy() == .prohibited)
        let bounds = NSRect(x: 0, y: 0, width: 450, height: 160)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: true)
        let left = NSTextView(frame: bounds), right = NSTextView(frame: bounds)
        [left, right].forEach {
            $0.isRichText = false
            window.contentView?.addSubview($0)
        }
        precondition(!window.isVisible && !app.isActive && app.keyWindow == nil)
        precondition(!DesktopSession.available(nil))
        precondition(!DesktopSession.available([kCGSessionOnConsoleKey: false]))
        precondition(!DesktopSession.available([kCGSessionOnConsoleKey: true, "CGSSessionScreenIsLocked": true]))
        precondition(DesktopSession.available([kCGSessionOnConsoleKey: true]))
        try policy()
        try spacing()
        try direct(window, left, right)
        try typing(right)
        precondition(!window.isVisible && !app.isActive && app.keyWindow == nil)
        print("PASS  Insertion policy, spacing, AppKit replacement, Unicode events and focus races")
    }
}
