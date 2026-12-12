import AppKit
import SwiftUI

/// Slide thumbnails, decoded small and off the main thread, kept in memory.
final class SlideThumbnails {
    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "victor-search.thumbnails", qos: .userInitiated, attributes: .concurrent)
    private var asked = Set<String>()
    private(set) var loading = 0

    /// The picture if it is in; otherwise nil now, and `arrived` once, when it is.
    func image(_ path: String, arrived: @escaping () -> Void) -> NSImage? {
        if let image = cache.object(forKey: path as NSString) { return image }
        guard asked.insert(path).inserted else { return nil }
        loading += 1
        queue.async {
            var image: NSImage?
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 520] as CFDictionary
            if let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
               let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                image = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
            }
            DispatchQueue.main.async {
                self.loading -= 1
                if let image {
                    self.cache.setObject(image, forKey: path as NSString)
                    arrived()
                } else {
                    self.asked.remove(path)   // not on disk yet: asked again at the next search
                }
            }
        }
        return nil
    }

    func forgetMisses() { asked = asked.filter { cache.object(forKey: $0 as NSString) != nil } }
}

/// Spotlight's look, measured on macOS 26.7 (dark) — `docs/victor-search.md`
/// has the table and how it was taken.
enum SpotlightLook {
    static let cornerRadius: CGFloat = 28
    static let selectionRadius: CGFloat = 18
    static let queryFont = NSFont.systemFont(ofSize: 26, weight: .regular)
    static let rowFont = NSFont.systemFont(ofSize: 17, weight: .regular)
    static let smallFont = NSFont.systemFont(ofSize: 15, weight: .regular)
    static let iconSize: CGFloat = 36
    static let iconLeft: CGFloat = 18
    static let rowTextLeft: CGFloat = 71
    static let glyphCentre = CGPoint(x: 32.25, y: 28)
    static let glyphPointSize: CGFloat = 24
    /// The typed text sits this much above the field's own centring.
    static let queryLift: CGFloat = 0.75
    /// The icon's centre is half a point under the row's.
    static let iconDrop: CGFloat = 0.5
    static let queryLeft: CGFloat = 60

    static func isDark(_ appearance: NSAppearance) -> Bool { appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    /// The selected row's plate and the separators: light on dark glass, dark on light.
    static func plate(_ dark: Bool) -> NSColor { dark ? NSColor.white.withAlphaComponent(0.155) : NSColor.black.withAlphaComponent(0.08) }
    static func hairline(_ dark: Bool) -> NSColor { dark ? NSColor.white.withAlphaComponent(0.15) : NSColor.black.withAlphaComponent(0.12) }
    /// Typed text and row titles: full white on the dark glass (not `labelColor`'s 85%).
    static func ink(_ dark: Bool) -> NSColor { dark ? .white : .black }
    static func caret(_ dark: Bool) -> NSColor { dark ? NSColor.white.withAlphaComponent(0.52) : NSColor.black.withAlphaComponent(0.5) }
    static func knob(_ dark: Bool) -> NSColor { dark ? NSColor.white.withAlphaComponent(0.27) : NSColor.black.withAlphaComponent(0.25) }

    /// A rounded rectangle with Apple's continuous corners, as the system draws its own.
    static func continuousPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
    }
}

/// Everything under the search field, drawn by hand from a `SearchLayout`: the
/// app rows (icon + name), a divider, the slides in tiers, a quiet note. Never
/// first responder — the keyboard stays in the field.
final class SearchResultsView: NSView {
    var onPick: (SearchSelection) -> Void = { _ in }
    let thumbnails = SlideThumbnails()
    private(set) var apps: [AppHit] = []
    private(set) var layout = SearchLayout(apps: 0, slides: [], note: false)
    private(set) var note: SlideNote?
    private(set) var selection: SearchSelection?
    private var hovered: SearchSelection? { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var icons: [String: NSImage] = [:]
    private let spinner = NSProgressIndicator()

    override init(frame: NSRect) {
        super.init(frame: frame)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var contentHeight: CGFloat { layout.height }
    var slides: [SlideHit] { layout.cells.map(\.hit) }

    func show(apps: [AppHit], slides: [SlideHit], note: SlideNote?, selection: SearchSelection?) {
        self.apps = apps
        self.note = note
        thumbnails.forgetMisses()
        layout = SearchLayout(apps: apps.count, slides: slides, note: note != nil)
        self.selection = selection
        hovered = nil
        setFrameSize(NSSize(width: SearchLayout.width, height: layout.height))
        if let rect = layout.note, note?.spins == true {
            spinner.frame = NSRect(x: rect.minX + 2, y: rect.midY - 8, width: 16, height: 16)
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        needsDisplay = true
    }

    func select(_ selection: SearchSelection?) {
        self.selection = selection
        needsDisplay = true
        if let selection, let rect = layout.rect(of: selection) {
            scrollToVisible(rect.insetBy(dx: 0, dy: -SearchLayout.headerHeight - 12))
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    private func hit(_ event: NSEvent) -> SearchSelection? { layout.hit(at: convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) { hovered = hit(event) }
    override func mouseExited(with event: NSEvent) { hovered = nil }
    override func mouseDown(with event: NSEvent) {}   // the click is taken at mouse up
    override func mouseUp(with event: NSEvent) {
        if let picked = hit(event) { onPick(picked) }
    }

    // MARK: Drawing

    private func icon(_ path: String) -> NSImage {
        if let image = icons[path] { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    private func fillPlate(_ rect: NSRect, radius: CGFloat, dark: Bool, strength: CGFloat = 1) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.addPath(SpotlightLook.continuousPath(rect, radius: radius))
        ctx.setFillColor(SpotlightLook.plate(dark).withAlphaComponent(SpotlightLook.plate(dark).alphaComponent * strength).cgColor)
        ctx.fillPath()
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = SpotlightLook.isDark(effectiveAppearance)
        for (i, rect) in layout.appRows.enumerated() where rect.intersects(dirtyRect) {
            if selection == .app(i) { fillPlate(rect, radius: SpotlightLook.selectionRadius, dark: dark) }
            else if hovered == .app(i) { fillPlate(rect, radius: SpotlightLook.selectionRadius, dark: dark, strength: 0.45) }
            let app = apps[i].app
            let side = SpotlightLook.iconSize
            icon(app.path).draw(in: NSRect(x: SpotlightLook.iconLeft, y: rect.midY - side / 2 + SpotlightLook.iconDrop, width: side, height: side),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                                hints: [.interpolation: NSImageInterpolation.high])
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let name = NSAttributedString(string: app.name, attributes: [
                .font: SpotlightLook.rowFont, .foregroundColor: SpotlightLook.ink(dark), .paragraphStyle: style])
            let height = ceil(name.size().height)
            name.draw(with: NSRect(x: SpotlightLook.rowTextLeft, y: rect.midY - height / 2,
                                   width: rect.maxX - 12 - SpotlightLook.rowTextLeft, height: height),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if let divider = layout.divider {
            SpotlightLook.hairline(dark).setFill()
            divider.fill(using: .sourceOver)
        }
        for header in layout.headers where header.rect.intersects(dirtyRect) { draw(header: header.tier, in: header.rect) }
        for (i, cell) in layout.cells.enumerated() where layout.highlight(slide: i).intersects(dirtyRect) {
            draw(cell, index: i, dark: dark)
        }
        if let note, let rect = layout.note {
            let text = NSAttributedString(string: note.text, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
            text.draw(at: NSPoint(x: rect.minX + (note.spins ? 26 : 2), y: rect.midY - text.size().height / 2))
        }
    }

    static func color(_ tier: Int) -> NSColor { tier == 3 ? .systemGreen : tier == 2 ? .systemOrange : .systemGray }

    /// ●●○ Maybe: as many dots lit, in the tier's colour, as the tier is good.
    private func draw(header tier: Int, in rect: NSRect) {
        let dot: CGFloat = 7
        var x = rect.minX + 1
        for i in 0..<3 {
            (i < tier ? Self.color(tier) : NSColor.labelColor.withAlphaComponent(0.2)).setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: rect.midY - dot / 2, width: dot, height: dot)).fill()
            x += dot + 3
        }
        let label = NSAttributedString(string: SlideSearch.tierName(tier), attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor])
        label.draw(at: NSPoint(x: x + 5, y: rect.midY - label.size().height / 2))
    }

    private func draw(_ cell: SearchLayout.Cell, index: Int, dark: Bool) {
        let hit = cell.hit, rect = cell.thumb
        let selected = selection == .slide(index), hovered = self.hovered == .slide(index)
        if selected { fillPlate(layout.highlight(slide: index), radius: 12, dark: dark) }
        else if hovered { fillPlate(layout.highlight(slide: index), radius: 12, dark: dark, strength: 0.45) }
        let dim: CGFloat = hit.tier == 1 && !selected && !hovered ? 0.7 : 1
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).addClip()
        // The plate: what shows while the picture loads, when there is none, and beside a 4:3 slide.
        (dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.07)).setFill()
        rect.fill(using: .sourceOver)
        let image = hit.thumb.flatMap { path in
            thumbnails.image(path) { [weak self] in self?.setNeedsDisplay(rect) }
        }
        if let image, image.size.width > 0, image.size.height > 0 {
            let scale = min(rect.width / image.size.width, rect.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                  width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: dim, respectFlipped: true,
                       hints: [.interpolation: NSImageInterpolation.high])
        }
        // The match bar, on a dark track so it reads on any slide.
        let track = NSRect(x: rect.minX, y: rect.maxY - 4, width: rect.width, height: 4)
        NSColor.black.withAlphaComponent(0.45).setFill()
        track.fill(using: .sourceOver)
        Self.color(hit.tier).withAlphaComponent(dim).setFill()
        NSRect(x: track.minX, y: track.minY, width: (track.width * hit.strength).rounded(), height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()

        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: 6, yRadius: 6)
        edge.lineWidth = 0.5
        NSColor.separatorColor.setStroke()
        edge.stroke()

        // The only text: deck and slide number; the number survives a long deck name.
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let color = selected ? NSColor.labelColor : NSColor.secondaryLabelColor.withAlphaComponent(dim == 1 ? 0.9 : 0.6)
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: color,
                                                         .paragraphStyle: style]
        var caption = cell.caption
        if hit.hidden == true, let eye = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: "hidden")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
                .applying(.init(paletteColors: [color]))) {
            eye.draw(in: NSRect(x: caption.minX, y: caption.midY - eye.size.height / 2,
                                width: eye.size.width, height: eye.size.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            caption.origin.x += eye.size.width + 4
            caption.size.width -= eye.size.width + 4
        }
        NSAttributedString(string: hit.caption, attributes: attributes)
            .draw(with: caption, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// 🔍 Victor Search — ⌘⌃3 from any app (`EventTapManager`), or the 🔍 button in
/// PowerPoint's title bar (powerpoint-addons' font bar, over `GET /victor-search`):
/// one box that finds **apps** (from the first character, instantly, from a
/// directory scan) and **slides** of the training decks (from two characters,
/// from the slide engine). It looks like Spotlight and takes the keyboard
/// without bringing this app forward (a non-activating panel). Arrows move
/// through the app rows, then the slides; Return or a click opens; ⌘⌃3 again,
/// Escape or a click elsewhere puts it away. `docs/victor-search.md`.
final class VictorSearchPanel: NSObject, NSTextFieldDelegate {

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        /// This app has no Edit menu: without this ⌘V dies with a beep — and a
        /// dictation (Walkie Talkie, Wispr Flow) arrives as a synthetic ⌘V.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.contains(.command), !mods.contains(.control), !mods.contains(.option),
                  let key = event.charactersIgnoringModifiers?.lowercased() else {
                return super.performKeyEquivalent(with: event)
            }
            let action: Selector?
            switch key {
            case "v": action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            case "z": action = mods.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: action = nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
            return super.performKeyEquivalent(with: event)
        }
    }

    private final class FlippedClipView: NSClipView {
        override var isFlipped: Bool { true }
    }

    static let placeholder = "Victor Search"
    static let usageURL = URL(fileURLWithPath: NSHomeDirectory() + "/.victor-addons/victor-search-usage.json")

    // The app index: one for every panel, scanned off the main thread.
    private static var apps: [AppEntry] = []
    private static var scanning = false
    private static func refreshApps() {
        if apps.isEmpty { apps = AppIndex.scan() }   // the very first open: a few directory listings, ~ms
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let fresh = AppIndex.scan()
            DispatchQueue.main.async { apps = fresh; scanning = false }
        }
    }

    private let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.fieldHeight),
                                 styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    private let field = NSTextField()
    private let results = SearchResultsView(frame: .zero)
    private let scroll = NSScrollView()
    private let separator = NSView()
    private let glyph = NSImageView()
    private let knob = NSView()
    /// The selected app's icon at the field's right end, as Spotlight shows its top hit.
    private let topIcon = NSImageView()
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()
    private let engine: SlideEngine?
    private var usage = AppUsage.load(from: VictorSearchPanel.usageURL)
    private var generation = 0              // only the answer to the latest query is shown
    private var request: URLSessionDataTask?
    private var debounce: DispatchWorkItem?
    private var appHits: [AppHit] = []
    private var slideHits: [SlideHit] = []
    private var slideNote: SlideNote?
    /// He moved the selection himself: later answers must not move it back.
    private var userMoved = false
    private var forcedNote: SlideNote?      // the off-screen render's "loading" state
    private var slidesOff = false           // the off-screen render's "apps" state
    private var placement = SearchPlacement(x: 0, top: 0, room: 2000)
    private var closedAt = Date.distantPast
    var onPickSlide: (SlideHit) -> Void = { _ in }

    /// `plain`: no glass (the off-screen render — glass is composited by the
    /// window server and does not come out of `cacheDisplay`).
    init(engine: SlideEngine? = .shared, plain: Bool = false) {
        self.engine = engine
        super.init()
        let frame = NSRect(x: 0, y: 0, width: SearchLayout.width, height: SearchLayout.fieldHeight)
        let content = NSView(frame: frame)
        content.autoresizingMask = [.width, .height]
        if #available(macOS 26.0, *), !plain {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = SpotlightLook.cornerRadius
            glass.contentView = content
            glass.autoresizingMask = [.width, .height]
            // Once the panel grows, the glass leaves a faint square-cornered halo
            // around its rounded shape: clip the window's content to that shape.
            let clipper = NSView(frame: frame)
            clipper.wantsLayer = true
            clipper.layer?.cornerRadius = SpotlightLook.cornerRadius
            clipper.layer?.cornerCurve = .continuous
            clipper.layer?.masksToBounds = true
            clipper.addSubview(glass)
            panel.contentView = clipper
        } else if !plain {
            let blur = NSVisualEffectView(frame: frame)
            blur.material = .menu
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = SpotlightLook.cornerRadius
            blur.layer?.cornerCurve = .continuous
            blur.layer?.masksToBounds = true
            blur.addSubview(content)
            panel.contentView = blur
        } else {
            let back = PlainBackground(frame: frame)
            back.addSubview(content)
            panel.contentView = back
        }

        let height = frame.height, width = frame.width
        let header = NSView(frame: NSRect(x: 0, y: height - SearchLayout.fieldHeight, width: width, height: SearchLayout.fieldHeight))
        header.autoresizingMask = [.width, .minYMargin]
        glyph.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: SpotlightLook.glyphPointSize, weight: .regular))
        glyph.contentTintColor = .secondaryLabelColor
        glyph.imageScaling = .scaleNone
        let c = SpotlightLook.glyphCentre
        glyph.frame = NSRect(x: c.x - 20, y: SearchLayout.fieldHeight - c.y - 20, width: 40, height: 40)
        field.font = SpotlightLook.queryFont
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString = NSAttributedString(string: Self.placeholder, attributes: [
            .font: SpotlightLook.queryFont, .foregroundColor: NSColor.secondaryLabelColor])
        field.delegate = self
        let fieldHeight = ceil(field.intrinsicContentSize.height)
        field.frame = NSRect(x: SpotlightLook.queryLeft - 2, y: ((SearchLayout.fieldHeight - fieldHeight) / 2).rounded() + SpotlightLook.queryLift,
                             width: width - SpotlightLook.queryLeft - 62, height: fieldHeight)
        field.autoresizingMask = [.width]
        topIcon.imageScaling = .scaleProportionallyUpOrDown
        topIcon.frame = NSRect(x: 607 - 16, y: SearchLayout.fieldHeight - 28.5 - 16, width: 32, height: 32)
        topIcon.autoresizingMask = [.minXMargin]
        topIcon.isHidden = true
        header.addSubview(topIcon)
        header.addSubview(glyph)
        header.addSubview(field)
        separator.wantsLayer = true
        separator.frame = NSRect(x: SearchLayout.contentInset, y: height - SearchLayout.fieldHeight - 1,
                                 width: width - 2 * SearchLayout.contentInset, height: 1)
        separator.autoresizingMask = [.width, .minYMargin]
        separator.isHidden = true
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: 0)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        // No system scroller: with a mouse plugged in it turns into the wide legacy
        // one and narrows the rows. Spotlight's own is a 3 pt knob — `knob`.
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        knob.wantsLayer = true
        knob.layer?.cornerRadius = 1.5
        knob.isHidden = true
        let clip = FlippedClipView()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = results
        for v in [scroll, separator, header, knob] as [NSView] { content.addSubview(v) }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) {
            [weak self] _ in self?.placeKnob()
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true

        results.onPick = { [weak self] picked in self?.pick(picked) }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) {
            [weak self] _ in self?.close(why: "lost the keyboard")
        }
    }

    /// The render's stand-in for the glass: Spotlight's measured fill and rim.
    private final class PlainBackground: NSView {
        override func draw(_ dirtyRect: NSRect) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let dark = SpotlightLook.isDark(effectiveAppearance)
            let path = SpotlightLook.continuousPath(bounds.insetBy(dx: 0.5, dy: 0.5), radius: SpotlightLook.cornerRadius)
            ctx.addPath(path)
            ctx.setFillColor((dark ? NSColor(white: 0.085, alpha: 1) : NSColor(white: 0.93, alpha: 1)).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor((dark ? NSColor(white: 0.38, alpha: 1) : NSColor(white: 1, alpha: 1)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    private func fit() {
        separator.isHidden = results.contentHeight == 0
        separator.layer?.backgroundColor = SpotlightLook.hairline(SpotlightLook.isDark(panel.effectiveAppearance)).cgColor
        panel.setFrame(placement.frame(results: results.contentHeight), display: true)
        let dark = SpotlightLook.isDark(panel.effectiveAppearance)
        field.textColor = SpotlightLook.ink(dark)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = SpotlightLook.caret(dark)
        placeKnob()
        // The window's shadow is cut from its shape: without this it keeps the
        // outline it had before the panel grew (a faint second corner, 2026-12-12).
        panel.displayIfNeeded()
        panel.invalidateShadow()
    }

    /// Spotlight's slim scroll knob, only when there is more than fits.
    private func placeKnob() {
        let visible = scroll.contentView.bounds, total = results.contentHeight
        knob.isHidden = total <= visible.height + 1 || visible.height < 40
        guard !knob.isHidden else { return }
        knob.layer?.backgroundColor = SpotlightLook.knob(SpotlightLook.isDark(panel.effectiveAppearance)).cgColor
        let track = visible.height - 6 - SpotlightLook.cornerRadius / 2
        let length = max(24, track * visible.height / total)
        let offset = (track - length) * min(1, max(0, visible.minY / (total - visible.height)))
        knob.frame = NSRect(x: SearchLayout.width - 6.5, y: scroll.frame.maxY - 3 - offset - length, width: 3, height: length)
    }

    var isOpen: Bool { panel.isVisible }
    var hasKeyboard: Bool { panel.isVisible && panel.isKeyWindow }

    /// What the HTTP hook answers.
    var stateJSON: String {
        let f = panel.frame
        return "{\"open\":\(isOpen),\"key\":\(hasKeyboard),\"apps\":\(appHits.count),\"slides\":\(slideHits.count),"
            + "\"frame\":[\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))]}"
    }

    func perform(_ action: SlideSearch.Action, source: String) {
        switch action {
        case .toggle: isOpen ? close(why: source) : open(source: source)
        case .open: if !isOpen { open(source: source) }
        case .close: close(why: source)
        case .state: break
        }
    }

    /// The font bar's 🔍 button: the click itself has just closed the panel if
    /// it was up (it took the keyboard away) — not open again.
    func toggleFromButton() {
        if Date().timeIntervalSince(closedAt) > 0.3 { perform(.toggle, source: "🔍 button") }
    }

    /// `at`: a fixed spot (the look test, beside the real Spotlight) instead of
    /// the screen under the mouse.
    func open(source: String, at spot: SearchPlacement? = nil, typed: String = "") {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.physical.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        placement = spot ?? SearchPlacement(visibleFrame: screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 1000))
        Self.refreshApps()
        engine?.ensureRunning()   // now, not at the first key: it has a model to load
        usage = AppUsage.load(from: Self.usageURL)
        field.stringValue = typed
        resetResults()
        fit()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        if !typed.isEmpty { field.currentEditor()?.selectedRange = NSRange(location: (typed as NSString).length, length: 0); search() }
        overlayInfo("🔍 Victor Search: open (\(source)) on \(screen?.localizedName ?? "?"), "
                    + (panel.isKeyWindow ? "has the keyboard" : "did NOT get the keyboard"))
    }

    private func resetResults() {
        generation += 1
        request?.cancel(); request = nil
        debounce?.cancel(); debounce = nil
        appHits = []; slideHits = []; slideNote = nil; userMoved = false
        results.show(apps: [], slides: [], note: nil, selection: nil)
        topIcon.isHidden = true
    }

    private func close(why: String) {
        guard panel.isVisible else { return }
        closedAt = Date()
        panel.orderOut(nil)   // first: giving up the key window comes back here
        field.stringValue = ""
        resetResults()
        overlayInfo("🔍 Victor Search: closed (\(why))")
    }

    private func pick(_ picked: SearchSelection) {
        switch picked {
        case .app(let i):
            guard i < appHits.count else { return }
            let app = appHits[i].app
            close(why: "launching \(app.name)")
            usage.noteLaunch(app.path)
            usage.save(to: Self.usageURL)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: config) { _, error in
                if let error { overlayError("🔍 Victor Search: \(app.name) did not open: \(error.localizedDescription)") }
            }
        case .slide(let i):
            guard i < results.slides.count else { return }
            let hit = results.slides[i]
            close(why: "picked \(hit.caption)")
            onPickSlide(hit)
        }
    }

    // MARK: Results

    private var typed: String { field.stringValue.trimmingCharacters(in: .whitespaces) }

    /// Draws what there is now. The selection stays on what he moved it to, if
    /// that is still there; otherwise it is the default one.
    private func refresh() {
        let previous: (app: String?, slide: SlideHit?) = {
            switch results.selection {
            case .app(let i)?: return (i < results.apps.count ? results.apps[i].app.path : nil, nil)
            case .slide(let i)?: return (nil, i < results.slides.count ? results.slides[i] : nil)
            case nil: return (nil, nil)
            }
        }()
        let pending = request != nil || debounce != nil
        var note = forcedNote ?? slideNote
        if note == nil, appHits.isEmpty, slideHits.isEmpty, !typed.isEmpty {
            note = pending ? .searching : .noMatch(typed)
        }
        results.show(apps: appHits, slides: slideHits, note: note, selection: nil)
        var selection = SearchLayout.defaultSelection(apps: appHits, slides: results.slides.count)
        if userMoved {
            if let path = previous.app, let i = appHits.firstIndex(where: { $0.app.path == path }) { selection = .app(i) }
            else if let slide = previous.slide, let i = results.slides.firstIndex(where: { $0.path == slide.path && $0.slide == slide.slide }) {
                selection = .slide(i)
            }
        }
        results.select(selection)
        showTopIcon()
        fit()
    }

    private func showTopIcon() {
        if case .app(let i)? = results.selection, i < results.apps.count {
            topIcon.image = NSWorkspace.shared.icon(forFile: results.apps[i].app.path)
            topIcon.isHidden = false
        } else {
            topIcon.isHidden = true
        }
    }

    func controlTextDidChange(_ obj: Notification) { search() }

    /// Apps at once; slides 150 ms after the last key — what an older query answers is dropped.
    private func search() {
        generation += 1
        request?.cancel(); request = nil
        debounce?.cancel(); debounce = nil
        userMoved = false
        slideNote = nil
        appHits = AppRanker.rank(query: typed, apps: Self.apps, usage: usage)
        if !slidesOff, let query = SlideSearch.query(typed: field.stringValue) {
            let mine = generation
            let work = DispatchWorkItem { [weak self] in
                guard let self, mine == self.generation else { return }
                self.debounce = nil
                self.fetch(query, mine)
            }
            debounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + SlideSearch.debounce, execute: work)
        } else {
            slideHits = []
        }
        refresh()
    }

    private func fetch(_ query: String, _ mine: Int) {
        guard let url = SlideSearch.searchURL(query: query) else { return }
        let task = session.dataTask(with: url) { [weak self] data, response, _ in
            let http = response as? HTTPURLResponse
            let hits = SlideSearch.decode(data, status: http?.statusCode)
            let semantic = SemanticState(header: http?.value(forHTTPHeaderField: "X-Semantic"))
            DispatchQueue.main.async {
                guard let self, mine == self.generation else { return }
                self.request = nil
                if let hits {
                    self.slideHits = hits
                    self.slideNote = semantic == .loading ? .semanticLoading : nil
                    self.refresh()
                    if semantic == .loading { self.awaitSemantic(query, mine) }
                } else {
                    // Nobody home (connection refused) or still loading its index:
                    // say so quietly — for the slides only — and ask again.
                    self.slideNote = .starting
                    self.refresh()
                    self.engine?.ensureRunning()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self, mine == self.generation else { return }
                        self.fetch(query, mine)
                    }
                }
            }
        }
        request = task
        task.resume()
        if slideHits.isEmpty { refresh() }   // "Searching slides…" only when there is nothing else to look at
    }

    /// The words matched already; when the model is in memory the same query is
    /// asked once more and the semantic hits join — `refresh` keeps his selection.
    private func awaitSemantic(_ query: String, _ mine: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, mine == self.generation, let engine = self.engine else { return }
            engine.health { [weak self] answers, semantic in
                guard let self, mine == self.generation else { return }
                switch (answers, semantic) {
                case (true, .ready): self.fetch(query, mine)
                case (true, .failed): self.slideNote = nil; self.refresh()
                default: self.awaitSemantic(query, mine)
                }
            }
        }
    }

    /// Up/down walk the rows and the slides; left/right move among slides and
    /// otherwise stay in the text; everything typed goes to the field.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        func move(_ dx: Int, _ dy: Int) -> Bool {
            guard let next = results.layout.move(from: results.selection, dx: dx, dy: dy) else { return false }
            if next != results.selection { userMoved = true }
            results.select(next)
            showTopIcon()
            return true
        }
        switch selector {
        case #selector(NSResponder.moveLeft(_:)): return move(-1, 0)
        case #selector(NSResponder.moveRight(_:)): return move(1, 0)
        case #selector(NSResponder.moveUp(_:)): _ = move(0, -1)
        case #selector(NSResponder.moveDown(_:)): _ = move(0, 1)
        case #selector(NSResponder.insertNewline(_:)):
            if let selection = results.selection { pick(selection) }   // nothing to open yet: Return waits
        case #selector(NSResponder.cancelOperation(_:)): close(why: "Esc")
        default: return false
        }
        return true
    }

    // MARK: Test hooks

    /// The real panel at a fixed spot of the primary screen (`x` from its left,
    /// `fromTop` from its top, in points) with `typed` in it — to photograph it
    /// where the real Spotlight was photographed.
    func openForLookTest(x: CGFloat, fromTop: CGFloat, typed: String) {
        guard let primary = NSScreen.screens.first?.frame else { return }
        let top = primary.maxY - fromTop
        if isOpen { close(why: "look test") }
        open(source: "look test", at: SearchPlacement(x: primary.minX + x, top: top, room: top - primary.minY - 24), typed: typed)
    }

    /// Every picture of the shown slides is in: the render waits for this.
    private var settled: Bool { request == nil && debounce == nil && results.thumbnails.loading == 0 }

    private static var renders: [VictorSearchPanel] = []

    /// The panel drawn far off every screen (no glass: a flat stand-in), with
    /// what `query` finds, saved as a PNG at `out` once the slides and their
    /// pictures are in (30 s at most). `state` "loading" pins the "Loading
    /// semantic search…" line, "apps" leaves the slides out.
    static func render(query: String, dark: Bool, state: String?, out: String) {
        let it = VictorSearchPanel(plain: true)
        renders.append(it)
        it.panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        it.panel.hasShadow = false
        it.placement = SearchPlacement(x: -30000, top: -20000, room: 2400)
        Self.refreshApps()
        it.fit()
        it.panel.orderFrontRegardless()
        it.field.stringValue = query
        it.panel.makeFirstResponder(nil)   // else the text shows selected
        if state == "loading" { it.forcedNote = .semanticLoading }
        if state == "apps" { it.slidesOff = true }
        if !query.isEmpty { it.search() }
        let started = Date()
        func snap() {
            if !it.settled, Date().timeIntervalSince(started) < 30 {
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: snap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                var ok = false
                if let view = it.panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil
                }
                overlayInfo("🔍 Victor Search: render “\(query)” \(dark ? "dark" : "light") → \(out) \(ok ? "ok" : "FAILED")")
                it.panel.orderOut(nil)
                renders.removeAll { $0 === it }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: snap)
    }
}
