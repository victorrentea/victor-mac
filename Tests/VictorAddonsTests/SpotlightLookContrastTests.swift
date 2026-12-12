import XCTest
import AppKit
@testable import VictorAddons

/// 2026-12-12: over a white backdrop the panel turned white and the typed text (white) vanished.
/// The glass is now Spotlight's steady dark one on any backdrop (measured A/B, `docs/victor-search.md`),
/// and this pins the floor that must hold whatever it matches: **every text ≥ 4.5:1 against the
/// panel's interior, over a black, a grey and a white backdrop**, bare and with results.
/// The off-screen previews could not catch it: they are drawn without a backdrop.
final class SpotlightLookContrastTests: XCTestCase {
    private let backdrops: [Double] = [0, 64, 128, 192, 255]
    private func alpha(_ c: NSColor) -> Double { Double(c.alphaComponent) }

    func testTheGlassModelIsWhatWasMeasured() {
        XCTAssertEqual(SpotlightLook.interior(overBackdrop: 0, expanded: false), 15)
        XCTAssertEqual(SpotlightLook.interior(overBackdrop: 128, expanded: false), 60)
        XCTAssertEqual(SpotlightLook.interior(overBackdrop: 255, expanded: false), 94)
        XCTAssertEqual(SpotlightLook.interior(overBackdrop: 255, expanded: true), 101)
        XCTAssertEqual(SpotlightLook.contrast(255, 0), 21, accuracy: 0.01)
        XCTAssertEqual(SpotlightLook.contrast(94, 255), 6.5, accuracy: 0.6, "white text on the glass over white: readable")
        XCTAssertLessThan(SpotlightLook.contrast(253, 255), 1.1, "what it was before: white on a white panel")
    }

    func testTypedTextAndRowTitlesAreWhiteAndReadable() {
        XCTAssertEqual(SpotlightLook.ink(true), .white)
        for b in backdrops {
            for expanded in [false, true] {
                let interior = SpotlightLook.interior(overBackdrop: b, expanded: expanded)
                XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(255, interior), 4.5, "typed text over \(b)")
            }
            // a row title on the selected row's plate
            let plate = SpotlightLook.blended(alpha: alpha(SpotlightLook.plate(true)), on: SpotlightLook.interior(overBackdrop: b, expanded: true))
            XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(255, plate), 4.5, "row title on the plate over \(b) (plate \(plate))")
        }
    }

    func testPlaceholderAndMagnifierAreAddedToTheGlass() {
        let added = Double(SpotlightLook.additiveGrey.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) * 255
        XCTAssertEqual(added, 124, accuracy: 0.5, "Spotlight: interior + 124 on every backdrop measured")
        for b in backdrops {
            let interior = SpotlightLook.interior(overBackdrop: b, expanded: false)
            XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(min(255, interior + added), interior), 4.5, "placeholder over \(b)")
        }
    }

    func testSecondaryTextDrawnByHandHoldsTheFloor() {
        let a = alpha(SpotlightLook.secondary(true))
        for b in backdrops {
            // slide captions, note headings, the quiet lines: on the panel with results
            let interior = SpotlightLook.interior(overBackdrop: b, expanded: true)
            XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(SpotlightLook.blended(alpha: a, on: interior), interior), 4.5, "caption over \(b)")
            // an unlit badge's key sits on the glass itself (no plate): on the bare field too
            let bare = SpotlightLook.interior(overBackdrop: b, expanded: false)
            XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(SpotlightLook.blended(alpha: a, on: bare), bare), 4.5, "badge key over \(b)")
        }
    }

    func testALitBadgeKeepsItsWhiteKeyReadableWhateverTheAccentColour() {
        func ratioOfWhite(on c: NSColor) -> Double {
            let rgb = c.usingColorSpace(.sRGB)!
            func lin(_ v: CGFloat) -> Double { let c = Double(v); return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 1.05 / (0.2126 * lin(rgb.redComponent) + 0.7152 * lin(rgb.greenComponent) + 0.0722 * lin(rgb.blueComponent) + 0.05)
        }
        let accents: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemGray,
                                  NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)]
        for accent in accents {
            XCTAssertGreaterThanOrEqual(ratioOfWhite(on: SpotlightLook.badgeFill(accent: accent)), 4.5, "\(accent)")
        }
        XCTAssertLessThan(ratioOfWhite(on: NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)), 4.5, "plain system blue would not do")
    }

    func testTheBottomRimFollowsTheLowerHalfOfTheOutline() {
        guard #available(macOS 26.0, *) else { return }
        let pill = SteadyGlass.lowerOutline(width: 640, height: 56, inset: 0.25).boundingBoxOfPath
        XCTAssertEqual(pill.minX, 0.25, accuracy: 0.01)
        XCTAssertEqual(pill.maxX, 639.75, accuracy: 0.01)
        XCTAssertEqual(pill.minY, 0.25, accuracy: 0.01, "along the bottom edge")
        XCTAssertEqual(pill.maxY, 28, accuracy: 0.01, "and no higher than mid-height: the upper rim is the glass's own")
        let tall = SteadyGlass.lowerOutline(width: 640, height: 400, inset: 0.75).boundingBoxOfPath
        XCTAssertEqual(tall.maxY, 200, accuracy: 0.01)
        XCTAssertGreaterThan(SteadyGlass.minHeight, 2 * SearchLayout.fieldHeight, "the glass is never as low as the bare field: low glass adapts to the backdrop")
    }
}
