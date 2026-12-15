import AppKit

/// The ⌥Tab strip: ⌘Tab's bar, with a picture of each page where ⌘Tab has an
/// app icon.
///
/// A dark translucent bar in the middle of the screen Chrome is on, one cell
/// per tab, the selected one on a lighter rounded plate. **It never takes
/// focus** (`.nonactivatingPanel`, keys arrive through the tap), so Chrome's
/// own focus — the address bar, a form field — is where it was when ⌥ is let go
/// on the same tab.
///
/// **Two departures from ⌘Tab**, both because tabs are not apps. Each cell is a
/// **thumbnail of the page** (Victor, 2026-12-12: *"ideal să se vadă și
/// thumbnails ale conținutului paginilor, nu doar favicon și titlul"*) with the
/// favicon and title under it; a tab Chrome has not shown since it started has
/// no picture yet and gets its favicon, large, in the same frame. And **every
/// cell carries its title**, dimmed, not only the selected one: five Gmail tabs
/// share one icon.
@MainActor
final class ChromeTabSwitcherOverlay {

    /// A cell's widest. Five of these are wider than the built-in Retina, so
    /// there they shrink together to fill it (`build`); this is the cap for a
    /// big external screen, where "as wide as fits" would be a billboard.
    private static let maxThumbWidth: CGFloat = 340
    /// Height over width of the picture's frame — a browser window's top part.
    private static let thumbAspect: CGFloat = 0.62
    private static let inset: CGFloat = 8          // plate around the picture
    /// Favicon 29 pt, title 21 pt: doubled from 18/13 on 2026-12-12 (Victor:
    /// *"mărește cu 100% mărimea rândului de text de sub + faviconul"*), then
    /// *"-20%"* the same evening.
    private static let titleRow: CGFloat = 42
    /// Room around the cells — enough for the last ✕, which overhangs its cell by
    /// 10 pt, to clear the bar's rounded corner.
    private static let padding: CGFloat = 20

    private final class StripPanel: NSPanel {
        init() {
            super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                       backing: .buffered, defer: false)
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            // ⌘Tab is dark in light mode too.
            appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// The page's picture, scaled to the frame's width and **cut from the top**:
    /// the top of a page (its header, its title) is what one recognises it by.
    /// Drawn by hand rather than as layer contents so the test snapshot,
    /// which renders views off-screen, shows it too.
    private final class ThumbView: NSView {
        var shot: NSImage?
        var favicon: NSImage?

        override func draw(_ dirtyRect: NSRect) {
            let frame = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
            NSGraphicsContext.current?.imageInterpolation = .high
            if let shot, shot.size.width > 0 {
                frame.addClip()
                let height = bounds.width * shot.size.height / shot.size.width
                shot.draw(in: NSRect(x: 0, y: bounds.height - height, width: bounds.width, height: height))
            } else {
                NSColor(white: 1, alpha: 0.08).setFill()
                frame.fill()
                let side = min(88, bounds.height * 0.5)
                favicon?.draw(in: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2,
                                         width: side, height: side))
            }
        }
    }

    /// The ✕ centred on the picture's top-right corner: closes that tab without
    /// leaving the strip. On every cell, dimmed, and full strength under the
    /// pointer (Victor, 2026-12-13: *"x să stea cumva mai pe colț. și să apară
    /// dimmed pe toate taburile arătate, nu doar la hover"* — it used to exist
    /// only on the hovered cell, 6 pt over the edge).
    ///
    /// Half of it hangs outside its cell, so it is a sibling of the cells in
    /// the bar rather than a child of one: a view gets no clicks outside its
    /// parent's bounds.
    private final class CloseButton: NSView {
        static let side: CGFloat = 36
        static let dimmed: CGFloat = 0.4
        var onClick: (() -> Void)?
        /// The pointer is over the cell this belongs to (the cell says so) or
        /// over the button itself (its own tracking area, for the half outside).
        var cellHovered = false { didSet { refresh() } }
        private var selfHovered = false { didSet { refresh() } }
        private func refresh() { alphaValue = cellHovered || selfHovered ? 1 : Self.dimmed }

        override init(frame: NSRect) {
            super.init(frame: frame)
            alphaValue = Self.dimmed
        }
        required init?(coder: NSCoder) { fatalError() }

        /// Where it sits for a cell at `cell` (in the bar's coordinates).
        static func frame(forCell cell: NSRect) -> NSRect {
            let inset = ChromeTabSwitcherOverlay.inset
            return NSRect(x: cell.maxX - inset - side / 2, y: cell.maxY - inset - side / 2,
                          width: side, height: side)
        }

        override func mouseEntered(with event: NSEvent) { selfHovered = true }
        override func mouseExited(with event: NSEvent) { selfHovered = false }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
        override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 0, alpha: 0.75).setFill()
            NSBezierPath(ovalIn: bounds).fill()
            NSColor(white: 1, alpha: 0.6).setStroke()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75)).stroke()
            let arm = bounds.width * 0.2
            let cross = NSBezierPath()
            cross.move(to: NSPoint(x: bounds.midX - arm, y: bounds.midY - arm))
            cross.line(to: NSPoint(x: bounds.midX + arm, y: bounds.midY + arm))
            cross.move(to: NSPoint(x: bounds.midX - arm, y: bounds.midY + arm))
            cross.line(to: NSPoint(x: bounds.midX + arm, y: bounds.midY - arm))
            cross.lineWidth = 2.2
            cross.lineCapStyle = .round
            NSColor.white.setStroke()
            cross.stroke()
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick?() }
    }

    /// One tab. Reports the pointer **moving** over it, not entering it: a cell
    /// rebuilt under a resting pointer would otherwise snatch the selection
    /// back from the keyboard on every Tab — ⌘Tab ignores a still mouse too.
    private final class CellView: NSView {
        var index = 0
        var onHover: ((Int) -> Void)?
        var onClick: ((Int) -> Void)?
        var onClose: ((Int) -> Void)?
        let close = CloseButton()
        let thumb = ThumbView()
        let favicon = NSImageView()
        let label = NSTextField(labelWithString: "")

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.cornerRadius = 12
            layer?.cornerCurve = .continuous
            let inset = ChromeTabSwitcherOverlay.inset, row = ChromeTabSwitcherOverlay.titleRow
            thumb.frame = NSRect(x: inset, y: row + 2, width: frame.width - inset * 2,
                                 height: frame.height - row - 2 - inset)
            favicon.imageScaling = .scaleProportionallyUpOrDown
            favicon.frame = NSRect(x: inset + 1, y: 7, width: 29, height: 29)
            label.font = .systemFont(ofSize: 21, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.frame = NSRect(x: inset + 38, y: 7, width: frame.width - inset * 2 - 38, height: 28)
            addSubview(thumb); addSubview(favicon); addSubview(label)
            // `close` is not added here: it lives in the bar, over the cells.
            close.onClick = { [weak self] in if let self { self.onClose?(self.index) } }
        }
        required init?(coder: NSCoder) { fatalError() }

        func paint(selected: Bool) {
            // Victor, 2026-12-15: the 0.22 plate alone "se vede prea slab", so the
            // selected cell also gets a white ring and the others dim further.
            layer?.backgroundColor = NSColor(white: 1, alpha: selected ? 0.34 : 0).cgColor
            layer?.borderWidth = selected ? 3 : 0
            layer?.borderColor = NSColor(white: 1, alpha: 0.9).cgColor
            label.textColor = NSColor(white: 1, alpha: selected ? 1 : 0.55)
            thumb.alphaValue = selected ? 1 : 0.7
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick?(index) }
        override func mouseMoved(with event: NSEvent) { close.cellHovered = true; onHover?(index) }
        override func mouseExited(with event: NSEvent) { close.cellHovered = false }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            // `.activeAlways`: the panel is never key and this app never active.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }

    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?

    private var panel: StripPanel?
    private var cells: [CellView] = []
    private var shown: [ChromeTabSwitcherPolicy.Tab] = []
    private var shownThumbs: [Int: String] = [:]
    /// Decoded favicons and thumbnails, keyed by their base64.
    private let images = NSCache<NSString, NSImage>()
    private static let noIcon = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)

    /// `thumbs`: base64 JPEG by tab id, for the tabs that have one.
    func show(tabs: [ChromeTabSwitcherPolicy.Tab], thumbs: [Int: String], index: Int, forTest: Bool = false) {
        if panel == nil || tabs != shown {
            // A tab closed from the strip: its cell is swept out to the left,
            // the ones after it close the gap, and the tab that joins comes in
            // from the right edge (Victor, 2026-12-13: *"o mică animație când
            // închid un tab așa, să swipe la stânga și să intre altul din
            // latura dreaptă"*). Any other change of list is just redrawn.
            let closed = panel == nil ? nil : ChromeTabSwitcherPolicy.closedIndex(from: shown, to: tabs)
            let ghost = closed.flatMap { i -> (image: NSImage, frame: NSRect)? in
                let cell = cells[i]
                guard let rep = cell.bitmapImageRepForCachingDisplay(in: cell.bounds) else { return nil }
                cell.cacheDisplay(in: cell.bounds, to: rep)
                let image = NSImage(size: cell.bounds.size)
                image.addRepresentation(rep)
                return (image, cell.frame)
            }
            let oldWidth = panel?.frame.width ?? 0
            build(tabs, thumbs: thumbs, forTest: forTest)
            if let closed, let ghost { animateClose(at: closed, ghost: ghost, oldWidth: oldWidth) }
        } else if thumbs != shownThumbs {
            // A picture arrived for a strip that is up: swap it in place.
            shownThumbs = thumbs
            for cell in cells {
                cell.thumb.shot = thumbs[tabs[cell.index].id].flatMap(image(base64:))
                cell.thumb.needsDisplay = true
            }
        }
        for cell in cells { cell.paint(selected: cell.index == index) }
        panel?.orderFrontRegardless()
        if forTest { writeSnapshot() }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        cells = []
        shown = []
        shownThumbs = [:]
    }

    private func build(_ tabs: [ChromeTabSwitcherPolicy.Tab], thumbs: [Int: String], forTest: Bool) {
        // Where Chrome is — `NSScreen.main` is the screen of the window with the
        // keyboard. Never the 🪞 invisible one; a test run stays off the Retina,
        // which is the screen the room sees; and a strip already up stays put.
        let physical = NSScreen.physical
        guard let screen = self.panel?.screen
            ?? (forTest ? NSScreen.offRetinaScreens.first : nil)
            ?? NSScreen.main.flatMap({ physical.contains($0) ? $0 : nil })
            ?? physical.first else { return }
        let panel = self.panel ?? StripPanel()
        self.panel = panel
        shown = tabs
        shownThumbs = thumbs

        let room = screen.frame.width - 48 - Self.padding * 2
        let cellWidth = min(Self.maxThumbWidth + Self.inset * 2, floor(room / CGFloat(tabs.count)))
        let thumbHeight = ((cellWidth - Self.inset * 2) * Self.thumbAspect).rounded()
        let cellSize = CGSize(width: cellWidth, height: Self.inset + thumbHeight + 2 + Self.titleRow)
        let size = CGSize(width: cellSize.width * CGFloat(tabs.count) + Self.padding * 2,
                          height: cellSize.height + Self.padding * 2)

        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 22
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true

        cells = tabs.enumerated().map { i, tab in
            let cell = CellView(frame: NSRect(origin: CGPoint(x: Self.padding + CGFloat(i) * cellSize.width,
                                                              y: Self.padding), size: cellSize))
            cell.index = i
            let icon = tab.icon.flatMap(image(base64:)) ?? Self.noIcon
            cell.favicon.image = icon
            cell.favicon.contentTintColor = NSColor(white: 1, alpha: 0.7)
            cell.thumb.favicon = icon
            cell.thumb.shot = thumbs[tab.id].flatMap(image(base64:))
            cell.label.stringValue = tab.title
            cell.onHover = { [weak self] i in self?.onHover?(i) }
            cell.onClick = { [weak self] i in self?.onClick?(i) }
            cell.onClose = { [weak self] i in self?.onClose?(i) }
            glass.addSubview(cell)
            return cell
        }
        // After every cell, so each ✕ is above the neighbour it overhangs.
        for cell in cells {
            cell.close.frame = CloseButton.frame(forCell: cell.frame)
            glass.addSubview(cell.close)
        }
        panel.contentView = glass

        let frame = screen.frame
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }

    /// The cells are already at their final places (`build`): put the ones from
    /// the closed cell onwards back one place to the right — the last of them,
    /// the newcomer, thereby starts outside the bar, which clips it — and let
    /// them glide home while a picture of the closed cell leaves to the left.
    private func animateClose(at closed: Int, ghost: (image: NSImage, frame: NSRect), oldWidth: CGFloat) {
        guard let glass = panel?.contentView else { return }
        // The bar is centred, so when it got narrower (nothing joined) every
        // old position sits half the difference further left in the new one.
        let shift = (oldWidth - glass.bounds.width) / 2
        let ghostView = NSImageView(frame: ghost.frame.offsetBy(dx: -shift, dy: 0))
        ghostView.image = ghost.image
        ghostView.imageScaling = .scaleAxesIndependently
        glass.addSubview(ghostView, positioned: .below, relativeTo: cells.first)

        let step = ghost.frame.width
        let moving = cells.filter { $0.index >= closed }
        let home = moving.map(\.frame)
        for cell in moving {
            cell.frame = cell.frame.offsetBy(dx: step, dy: 0)
            cell.close.frame = CloseButton.frame(forCell: cell.frame)
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            for (cell, frame) in zip(moving, home) {
                cell.animator().frame = frame
                cell.close.animator().frame = CloseButton.frame(forCell: frame)
            }
            ghostView.animator().frame = ghostView.frame.offsetBy(dx: -step * 0.6, dy: 0)
            ghostView.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { ghostView.removeFromSuperview() }
        })
    }

    private func image(base64: String) -> NSImage? {
        if let cached = images.object(forKey: base64 as NSString) { return cached }
        guard let data = Data(base64Encoded: base64), let image = NSImage(data: data) else { return nil }
        images.setObject(image, forKey: base64 as NSString)
        return image
    }

    /// `/tmp/tab-switcher.png` — a screenshot needs Screen Recording, which an
    /// agent's shell does not have. The glass does not render off-screen, so
    /// the cells are painted over a plain dark fill.
    private func writeSnapshot() {
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let out = NSImage(size: view.bounds.size)
        out.lockFocus()
        NSColor(white: 0.15, alpha: 1).setFill()
        view.bounds.fill()
        rep.draw(in: view.bounds)
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?
            .representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: "/tmp/tab-switcher.png"))
    }
}
