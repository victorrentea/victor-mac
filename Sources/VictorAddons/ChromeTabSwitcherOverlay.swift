import AppKit

/// The ⌃Tab strip: ⌘Tab's look, with favicons for app icons.
///
/// A dark translucent bar in the middle of the screen Chrome is on, one cell
/// per tab, the selected one on a lighter rounded plate. **It never takes
/// focus** (`.nonactivatingPanel`, keys arrive through the tap), so Chrome's
/// own focus — the address bar, a form field — is where it was when ⌃ is let go
/// on the same tab.
///
/// **One departure from ⌘Tab: every cell carries its title**, dimmed, not only
/// the selected one. Apps are told apart by their icons; five Gmail tabs are
/// not.
@MainActor
final class ChromeTabSwitcherOverlay {

    private static let cell = CGSize(width: 124, height: 132)
    private static let plate: CGFloat = 96
    private static let icon: CGFloat = 64
    private static let padding: CGFloat = 16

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

    /// One tab. Reports the pointer **moving** over it, not entering it: a cell
    /// rebuilt under a resting pointer would otherwise snatch the selection
    /// back from the keyboard on every Tab — ⌘Tab ignores a still mouse too.
    private final class CellView: NSView {
        var index = 0
        var onHover: ((Int) -> Void)?
        var onClick: ((Int) -> Void)?
        let plate = NSView()
        let image = NSImageView()
        let label = NSTextField(labelWithString: "")

        override init(frame: NSRect) {
            super.init(frame: frame)
            plate.wantsLayer = true
            plate.layer?.cornerRadius = 18
            plate.layer?.cornerCurve = .continuous
            image.imageScaling = .scaleProportionallyUpOrDown
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            addSubview(plate); addSubview(image); addSubview(label)
            let p = ChromeTabSwitcherOverlay.plate, i = ChromeTabSwitcherOverlay.icon
            plate.frame = NSRect(x: (frame.width - p) / 2, y: frame.height - p, width: p, height: p)
            image.frame = plate.frame.insetBy(dx: (p - i) / 2, dy: (p - i) / 2)
            label.frame = NSRect(x: 4, y: 8, width: frame.width - 8, height: 16)
        }
        required init?(coder: NSCoder) { fatalError() }

        func paint(selected: Bool) {
            plate.layer?.backgroundColor = NSColor(white: 1, alpha: selected ? 0.2 : 0).cgColor
            label.textColor = NSColor(white: 1, alpha: selected ? 1 : 0.55)
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick?(index) }
        override func mouseMoved(with event: NSEvent) { onHover?(index) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            // `.activeAlways`: the panel is never key and this app never active.
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }
    }

    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?

    private var panel: StripPanel?
    private var cells: [CellView] = []
    private var shown: [ChromeTabSwitcherPolicy.Tab] = []
    private let icons = NSCache<NSString, NSImage>()
    private static let noIcon = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)

    func show(tabs: [ChromeTabSwitcherPolicy.Tab], index: Int, forTest: Bool = false) {
        if panel == nil || tabs != shown { build(tabs, forTest: forTest) }
        for cell in cells { cell.paint(selected: cell.index == index) }
        panel?.orderFrontRegardless()
        if forTest { writeSnapshot() }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        cells = []
        shown = []
    }

    private func build(_ tabs: [ChromeTabSwitcherPolicy.Tab], forTest: Bool) {
        let panel = self.panel ?? StripPanel()
        self.panel = panel
        shown = tabs

        let size = CGSize(width: Self.cell.width * CGFloat(tabs.count) + Self.padding * 2,
                          height: Self.cell.height + Self.padding * 2)
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 26
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true

        cells = tabs.enumerated().map { i, tab in
            let cell = CellView(frame: NSRect(x: Self.padding + CGFloat(i) * Self.cell.width, y: Self.padding,
                                              width: Self.cell.width, height: Self.cell.height))
            cell.index = i
            cell.image.image = image(for: tab)
            cell.image.contentTintColor = NSColor(white: 1, alpha: 0.7)
            cell.label.stringValue = tab.title
            cell.onHover = { [weak self] i in self?.onHover?(i) }
            cell.onClick = { [weak self] i in self?.onClick?(i) }
            glass.addSubview(cell)
            return cell
        }
        panel.contentView = glass

        // Where Chrome is — `NSScreen.main` is the screen of the window with the
        // keyboard. Never the 🪞 invisible one; and a test run stays off the
        // Retina, which is the screen the room sees.
        let physical = NSScreen.physical
        guard let screen = (forTest ? NSScreen.offRetinaScreens.first : nil)
            ?? NSScreen.main.flatMap({ physical.contains($0) ? $0 : nil })
            ?? physical.first else { return }
        let frame = screen.frame
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                              width: size.width, height: size.height), display: true)
    }

    private func image(for tab: ChromeTabSwitcherPolicy.Tab) -> NSImage? {
        guard let icon = tab.icon else { return Self.noIcon }
        if let cached = icons.object(forKey: icon as NSString) { return cached }
        guard let data = Data(base64Encoded: icon), let image = NSImage(data: data) else { return Self.noIcon }
        icons.setObject(image, forKey: icon as NSString)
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
