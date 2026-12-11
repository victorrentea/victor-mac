import AppKit

/// 💬 The participants' words in the **bottom-right corner** of a screen: **small
/// and for Victor alone, big and shared while the pointer rests on it**
/// (2026-12-11). Victor: *"in small, decent font I can read. But then when I
/// hover it, it should go bigger for everyone to see"*, then *"să stea în colț,
/// dreapta jos … ideal să n-apară în share-ul de Zoom sau Teams decât dacă le
/// fac mari"*.
///
/// - Two lines at 15 pt, 560 pt wide, flush with the bottom and right edges
///   (the box Victor drew was ~550 × 47 pt); under the pointer, three lines at
///   30 pt, 80 % of the screen wide. It grows **left and up from the same
///   corner**, so the pointer that made it grow is still inside it and it
///   cannot flap.
/// - **Small = out of the share, big = in it**: `sharingType` `.none` while
///   small, `.readOnly` while big. Zoom honours `.none` (checked for 👤
///   `FaceShadow` against Zoom's own composite, 2026-12-10).
/// - Clicks go through (`ignoresMouseEvents`); the hover is read by polling
///   the pointer, as `LiveCaptionBand` does.
/// - Only the *end* of what was said is shown: leading words are dropped until
///   the text fits. The volatile guess is drawn dimmer than the finals.
/// - Gone after 12 s without a new word, unless the pointer is on it.
final class CallCaptionsPill {
    struct Look {
        let font: NSFont
        let maxLines: Int
        let padX: CGFloat
        let padY: CGFloat
        let backdrop: CGFloat
    }
    static let small = Look(font: .systemFont(ofSize: 15, weight: .semibold), maxLines: 2,
                            padX: 12, padY: 7, backdrop: 0.55)
    static let big = Look(font: .systemFont(ofSize: 30, weight: .semibold), maxLines: 3,
                          padX: 22, padY: 12, backdrop: 0.72)
    static let smallWidth: CGFloat = 560
    static let idleHide: TimeInterval = 12

    private let panel: NSPanel
    private let view = PillView()
    private(set) var screen: NSScreen?
    private var finals = ""
    private var volatile = ""
    private(set) var hovered = false
    /// `/test/call-captions?hover=1|0` stands in for the pointer; nil = the real one.
    var testHover: Bool? { didSet { pollHover() } }
    /// `/test/call-captions?capturable=1`: let `screencapture` see the small one too
    /// (only ever with `screen=ext`).
    var testCapturable = false { didSet { applySharing() } }
    private var lastTextAt = Date.distantPast
    private var timer: Timer?
    private(set) var isShown = false

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.smallWidth, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        panel.alphaValue = 0
        panel.sharingType = .none
    }

    /// Small: nobody in the call sees it. Big: it is what the room should read.
    private func applySharing() {
        panel.sharingType = hovered || testCapturable ? .readOnly : .none
    }
    var isShared: Bool { panel.sharingType != .none }

    func attach(to screen: NSScreen) {
        self.screen = screen
        if isShown { layout(animated: false) }
    }

    func detach() {
        timer?.invalidate(); timer = nil
        finals = ""; volatile = ""
        hide()
    }

    func setText(finals: String, volatile: String) {
        let changed = finals != self.finals || volatile != self.volatile
        self.finals = finals
        self.volatile = volatile
        guard changed, !(finals.isEmpty && volatile.isEmpty) else { return }
        lastTextAt = Date()
        show()
        layout(animated: false)
    }

    var frame: NSRect { panel.frame }
    var shownText: String { view.text?.string ?? "" }
    var fontSize: CGFloat { (hovered ? Self.big : Self.small).font.pointSize }

    // MARK: - Show / hide

    private func show() {
        if timer == nil {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        guard !isShown else { return }
        isShown = true
        layout(animated: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard isShown else { return }
        isShown = false
        hovered = false
        applySharing()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.4
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isShown else { return }
            self.panel.orderOut(nil)
        })
    }

    private func tick() {
        guard isShown else { return }
        pollHover()
        if !hovered, Date().timeIntervalSince(lastTextAt) > Self.idleHide { hide() }
    }

    private func pollHover() {
        guard isShown else { return }
        let now: Bool
        if let testHover {
            now = testHover
        } else {
            // A little slack on the way out, so the edge cannot flap.
            let zone = hovered ? panel.frame.insetBy(dx: -8, dy: -8) : panel.frame
            now = zone.contains(NSEvent.mouseLocation)
        }
        guard now != hovered else { return }
        hovered = now
        if hovered { lastTextAt = Date() }
        applySharing()
        layout(animated: true)
    }

    // MARK: - Layout

    private func layout(animated: Bool) {
        guard let screen else { return }
        let look = hovered ? Self.big : Self.small
        // The full frame, like the bottom-left pills: the Dock is on the left and hides.
        let sf = screen.frame
        let width = hovered ? (sf.width * 0.8).rounded() : min(Self.smallWidth, sf.width - 32)
        let textWidth = width - 2 * look.padX
        let text = fitted(look: look, width: textWidth)
        let textHeight = ceil(text.boundingRect(with: NSSize(width: textWidth, height: 10_000),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        let lineHeight = ceil(look.font.ascender - look.font.descender + look.font.leading)
        let height = max(textHeight, lineHeight) + 2 * look.padY
        let frame = NSRect(x: sf.maxX - width, y: sf.minY, width: width, height: height)
        view.text = text
        view.look = look
        // Always through the animator, even when not animated: a plain setFrame
        // during the 0.15 s hover animation was overridden when that animation
        // landed (seen 2026-12-11: a 2-line text in a 1-line pill). A new animator
        // call replaces the one in flight, so the last frame asked for wins.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.15 : 0
            panel.animator().setFrame(frame, display: true)
        }
        view.needsDisplay = true
    }

    /// The end of the text that fits in `look.maxLines` lines of `width`.
    private func fitted(look: Look, width: CGFloat) -> NSAttributedString {
        let finalWords = finals.split(separator: " ").map(String.init)
        let volatileWords = volatile.split(separator: " ").map(String.init)
        let total = finalWords.count + volatileWords.count
        let lineHeight = look.font.ascender - look.font.descender + look.font.leading
        let maxHeight = lineHeight * CGFloat(look.maxLines) + 1
        let build: (Int) -> NSAttributedString = { drop in
            let out = NSMutableAttributedString()
            let para = NSMutableParagraphStyle()
            para.alignment = .left
            para.lineBreakMode = .byWordWrapping
            let f = finalWords.dropFirst(min(drop, finalWords.count)).joined(separator: " ")
            let v = volatileWords.dropFirst(max(0, drop - finalWords.count)).joined(separator: " ")
            out.append(NSAttributedString(string: f, attributes: [
                .font: look.font, .foregroundColor: NSColor.white, .paragraphStyle: para]))
            if !v.isEmpty {
                out.append(NSAttributedString(string: (f.isEmpty ? "" : " ") + v, attributes: [
                    .font: look.font, .foregroundColor: NSColor.white.withAlphaComponent(0.6),
                    .paragraphStyle: para]))
            }
            return out
        }
        let drop = CallCaptionsText.wordsToDrop(total: total) { drop in
            build(drop).boundingRect(with: NSSize(width: width, height: 10_000),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading]).height <= maxHeight
        }
        return build(drop)
    }

    private final class PillView: NSView {
        var text: NSAttributedString?
        var look: Look = CallCaptionsPill.small
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            // Flush in the corner: only the top-left corner is rounded (flipped view).
            let r = min(12, bounds.height / 2)
            let b = bounds
            let path = NSBezierPath()
            path.move(to: NSPoint(x: b.maxX, y: b.minY))
            path.line(to: NSPoint(x: b.minX + r, y: b.minY))
            path.appendArc(withCenter: NSPoint(x: b.minX + r, y: b.minY + r), radius: r,
                           startAngle: 270, endAngle: 180, clockwise: true)
            path.line(to: NSPoint(x: b.minX, y: b.maxY))
            path.line(to: NSPoint(x: b.maxX, y: b.maxY))
            path.close()
            NSColor.black.withAlphaComponent(look.backdrop).setFill()
            path.fill()
            guard let text else { return }
            // `draw(in:)` silently drops a last line that does not fit whole, and
            // two lines measured 36 pt ran a fraction over a 36 pt box (seen
            // 2026-12-11): give the text room below; the view clips anyway.
            var rect = bounds.insetBy(dx: look.padX, dy: look.padY)
            rect.size.height += look.padY + 20
            text.draw(in: rect)
        }
    }
}
