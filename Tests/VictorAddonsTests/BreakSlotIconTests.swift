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
            (dark ? NSColor.black : NSColor(white: 0.93, alpha: 1)).setFill()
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

    func testTheFrameIsRedAndTheButtonsTakeTheBarsTextColourOnBothMenuBars() {
        let title = BreakTimeMirrorPolicy.title(remaining: 255, paused: false)
        let layout = BreakSlotIcon.layout(title: title)
        for dark in [true, false] {
            for paused in [false, true] {
                let rep = render(title, paused: paused, dark: dark)
                // Middle of the left edge: on the 1 pt frame line.
                let c = rep.colorAt(x: 1, y: rep.pixelsHigh / 2)!
                XCTAssertGreaterThan(c.redComponent, 0.7, "frame, dark=\(dark)")
                XCTAssertLessThan(c.greenComponent, 0.45, "frame, dark=\(dark)")
                // Just inside the frame, left of the cup: still the bar.
                let inside = rep.colorAt(x: 5, y: rep.pixelsHigh / 2)!
                XCTAssertEqual(inside.redComponent, inside.blueComponent, accuracy: 0.05, "inside, dark=\(dark)")
                // The middle of ⏹ is solid glyph: light on a dark bar, dark on a light one.
                let stop = rep.colorAt(x: Int(layout.stop.midX * 2), y: rep.pixelsHigh / 2)!
                if dark { XCTAssertGreaterThan(stop.redComponent, 0.75) } else { XCTAssertLessThan(stop.redComponent, 0.3) }
            }
        }
    }

    func testPauseAndPlayShareOneCellSoNothingShifts() {
        let running = BreakSlotIcon.layout(title: BreakTimeMirrorPolicy.title(remaining: 255, paused: false))
        // The slot never puts ⏸ in the badge's text: paused or not, same title, same layout.
        XCTAssertEqual(running.pause.width, BreakSlotIcon.buttonWidth)
        XCTAssertEqual(running.stop.width, BreakSlotIcon.buttonWidth)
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
        XCTAssertEqual(l.part(atX: l.badge.maxX + 1), .badge)   // the gap
        XCTAssertEqual(l.part(atX: -3), .badge)
        XCTAssertEqual(l.part(atX: l.stop.maxX + 4), .stop)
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
