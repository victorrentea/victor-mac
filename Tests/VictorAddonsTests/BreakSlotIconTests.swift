import AppKit
import XCTest
@testable import VictorAddons

/// ☕ The break badge in the 🧠 menu-bar slot: cup + time inside one thin rounded frame.
final class BreakSlotIconTests: XCTestCase {
    private func render(_ title: String, paused: Bool, dark: Bool) -> NSBitmapImageRep {
        let size = BreakSlotIcon.size(title: title)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * 2, pixelsHigh: Int(size.height) * 2,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            // Dark: the blue of Victor's real, translucent bar (sampled off his screenshot).
            (dark ? NSColor(deviceRed: 52 / 255, green: 131 / 255, blue: 190 / 255, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(origin: .zero, size: size).fill()
            BreakSlotIcon.draw(title: title, paused: paused)
            NSGraphicsContext.restoreGraphicsState()
        }
        // `BREAK_SLOT_PNG_DIR=/some/dir swift test --filter BreakSlotIconTests` leaves the pictures to look at.
        if let dir = ProcessInfo.processInfo.environment["BREAK_SLOT_PNG_DIR"] {
            let name = "slot-\(dark ? "dark" : "light")-\(paused ? "paused" : "running").png"
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        return rep
    }

    func testItFitsTheMenuBarAndKeepsItsWidthAsTheSecondsTick() {
        XCTAssertLessThanOrEqual(BreakSlotIcon.height, NSStatusBar.system.thickness)
        // Monospaced digits: the frame must not breathe every second.
        XCTAssertEqual(BreakSlotIcon.size(title: "☕ 04:15").width, BreakSlotIcon.size(title: "☕ 11:11").width)
    }

    func testTheFrameAndTheButtonsTakeTheBarsInkOnBothMenuBars() {
        let title = BreakTimeMirrorPolicy.title(remaining: 255, paused: false)
        let layout = BreakSlotIcon.layout(title: title)
        for dark in [true, false] {
            for paused in [false, true] {
                let rep = render(title, paused: paused, dark: dark)
                // The frame is the bar's ink too since 618ee15 (Victor: white, not red): white on
                // the dark bar, black on the light one. Middle of the left edge, then the far
                // side of ⏹ — the same one frame closes there.
                for (what, x) in [("frame", 1), ("frame end", rep.pixelsWide - 2)] {
                    let c = rep.colorAt(x: x, y: rep.pixelsHigh / 2)!
                    let (lo, hi) = (min(c.redComponent, c.greenComponent, c.blueComponent),
                                    max(c.redComponent, c.greenComponent, c.blueComponent))
                    if dark { XCTAssertGreaterThan(lo, 0.9, "\(what), dark") } else { XCTAssertLessThan(hi, 0.25, "\(what), light") }
                }
                // The middle of ⏹ is solid glyph in the bar's text colour: white on dark, black on light.
                let stop = rep.colorAt(x: Int((layout.stop.minX + BreakSlotIcon.buttonWidth / 2) * 2), y: rep.pixelsHigh / 2)!
                if dark {
                    XCTAssertGreaterThan(min(stop.redComponent, stop.greenComponent, stop.blueComponent), 0.9)
                } else {
                    XCTAssertLessThan(max(stop.redComponent, stop.greenComponent, stop.blueComponent), 0.25)
                }
            }
        }
    }

    func testTheTimeIsTheBarsTextColourNotRed() {
        let color = BreakSlotIcon.text("☕ 04:15").attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, BreakSlotIcon.ink.withAlphaComponent(1))
        let font = BreakSlotIcon.text("☕ 04:15").attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
    }

    func testPauseAndPlayShareOneCellSoNothingShifts() {
        let running = BreakSlotIcon.layout(title: BreakTimeMirrorPolicy.title(remaining: 255, paused: false))
        // The slot never puts ⏸ in the badge's text: paused or not, same title, same layout.
        XCTAssertEqual(running.pause.width, BreakSlotIcon.buttonWidth)
        XCTAssertEqual(running.stop.minX, running.pause.maxX)   // one frame, no gap between the parts
        XCTAssertEqual(running.size.width, running.stop.maxX)
        XCTAssertEqual(BreakSlotIcon.image(title: "☕ 04:15", paused: true).size,
                       BreakSlotIcon.image(title: "☕ 04:15", paused: false).size)
    }

    func testAClickLandsOnThePartUnderIt() {
        let l = BreakSlotIcon.layout(title: "☕ 04:15")
        XCTAssertEqual(l.part(atX: l.badge.midX), .badge)
        XCTAssertEqual(l.part(atX: l.pause.midX), .pause)
        XCTAssertEqual(l.part(atX: l.pause.minX), .pause)
        XCTAssertEqual(l.part(atX: l.stop.midX), .stop)
        XCTAssertEqual(l.part(atX: l.badge.maxX - 1), .badge)
        XCTAssertEqual(l.part(atX: -3), .badge)
        XCTAssertEqual(l.part(atX: l.stop.maxX + 4), .stop)
    }

    /// The countdown to the break (2026-12-04): `→☕ 9:42 │ ⏸`, no ⏹ — ⏸ is the last cell
    /// and takes the frame's round end, and no click can land on a ⏹ that is not drawn.
    func testTheCountdownBadgeHasPauseButNoStop() {
        let l = BreakSlotIcon.layout(title: "→☕ 9:42", stop: false)
        XCTAssertFalse(l.hasStop)
        XCTAssertEqual(l.pause.width, BreakSlotIcon.buttonWidth + 2)
        XCTAssertEqual(l.size.width, l.pause.maxX)
        XCTAssertEqual(l.part(atX: l.pause.midX), .pause)
        XCTAssertEqual(l.part(atX: l.size.width + 4), .pause)
        XCTAssertLessThan(l.size.width, BreakSlotIcon.layout(title: "→☕ 9:42").size.width)
        XCTAssertEqual(BreakSlotIcon.image(title: "→☕ 9:42", paused: false, stop: false).size, l.size)
    }

    func testARedFlashOnlyWhenAMinuteLands() {
        let red = BreakSlotIcon.text("→☕ 9:42", flash: true).attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor
        XCTAssertEqual(red, NSColor.systemRed)
        let ink = BreakSlotIcon.text("→☕ 9:42").attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor
        XCTAssertEqual(ink, BreakSlotIcon.ink.withAlphaComponent(1))
    }

    func testEachButtonHasItsOwnTooltip() {
        XCTAssertTrue(BreakSlotMenu.tip(.pause, paused: false).hasPrefix("Pause"))
        XCTAssertTrue(BreakSlotMenu.tip(.pause, paused: true).hasPrefix("Resume"))
        XCTAssertTrue(BreakSlotMenu.tip(.stop, paused: false).hasPrefix("Stop"))
    }

    func testTheMenuRowSaysWhatAClickDoesNow() {
        XCTAssertEqual(BreakSlotMenu.pauseTitle(paused: false), "Pause the break")
        XCTAssertEqual(BreakSlotMenu.pauseTitle(paused: true), "Resume the break")
    }
}
