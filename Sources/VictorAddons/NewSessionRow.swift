import AppKit

/// ▶️ **Date + name + Start, typed straight into the menu** (2026-12-16, Victor: *"pornirea
/// sesiunii să se întâmple inline în meniu, fără fereastră nouă"*). The view of the first row
/// of 🟡 Start session. The name takes the keyboard when the submenu opens.
///
/// ⭐️ + date stand exactly over the emoji + date of the folders below (*"să se alinieze
/// perfect"*), in the menu's own font; the date is wide enough for `2026-12-31..01-02`.
final class NewSessionRow: NSView, NSTextFieldDelegate {
    var onStart: ((String) -> Void)?

    let date = MenuTextField(string: "")
    let topic = MenuTextField(string: "")
    private let start = NSButton(title: "Start", target: nil, action: nil)
    /// Where AppKit starts a row's title, and how far a rounded field sets its text in.
    static let titleX: CGFloat = 14
    static let fieldInset: CGFloat = 4

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 30))
        autoresizingMask = .width
        let font = NSFont.menuFont(ofSize: 0)
        let star = NSTextField(labelWithString: "⭐️")
        star.font = font
        star.sizeToFit()
        star.setFrameOrigin(NSPoint(x: Self.titleX, y: (30 - star.frame.height) / 2))
        addSubview(star)
        let emoji = ("👨‍🏫 " as NSString).size(withAttributes: [.font: font]).width
        date.frame = NSRect(x: Self.titleX + emoji - Self.fieldInset, y: 4, width: 138, height: 22)
        topic.frame = NSRect(x: date.frame.maxX + 6, y: 4, width: 278 - date.frame.maxX, height: 22)
        topic.autoresizingMask = .width
        topic.placeholderString = "Workshop name@company"
        start.frame = NSRect(x: 290, y: 1, width: 60, height: 28)
        start.autoresizingMask = .minXMargin
        start.bezelStyle = .rounded
        start.controlSize = .small
        start.target = self
        start.action = #selector(startAction)
        for field in [date, topic] {
            field.font = font
            field.bezelStyle = .roundedBezel
            field.cell?.isScrollable = true
            field.cell?.wraps = false
            field.delegate = self
            addSubview(field)
        }
        addSubview(start)
        reset()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Today, no name: after a session started. A failed start keeps what was typed.
    func reset() {
        topic.stringValue = ""
        day = ""
        refresh()
    }

    private var day = ""
    private func refresh() {
        let today = TrainingSessionControl.today()
        if today != day { day = today; date.stringValue = today }   // the app runs for days
        start.isEnabled = name != nil
    }

    private var name: String? {
        guard TrainingSessionControl.isValidDate(date.stringValue) else { return nil }
        return TrainingSessionControl.sessionName(date: date.stringValue, topic: topic.stringValue)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        refresh()
        // Once the menu window is up; `.common` because the menu is tracking.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeKey()
            window.makeFirstResponder(self.topic)
        }
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            startAction()
            return true
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            window?.makeFirstResponder(control === topic ? date : topic)
            // At the end, not all selected: an interval is today's date plus `..17`.
            if control === topic { date.currentEditor()?.selectedRange = NSRange(location: date.stringValue.utf16.count, length: 0) }
            return true
        default:
            return false
        }
    }

    @objc private func startAction() {
        guard let name else { return }
        onStart?(name)
    }
}

/// An app with no Edit menu gets no ⌘V / ⌘C / ⌘X / ⌘A in its fields: handled here.
final class MenuTextField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, let editor = currentEditor(),
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "v": editor.paste(nil)
        case "c": editor.copy(nil)
        case "x": editor.cut(nil)
        case "a": editor.selectAll(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
