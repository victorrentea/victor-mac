import XCTest
@testable import VictorAddons

/// 🔦 The glass's mask, read back pixel by pixel: opaque outside the box, clear in
/// its middle, a ramp inwards from its edge between — and the right way up (a CGImage's first row is
/// its top, the canvas counts y up from the bottom).
final class GlassSpotlightMaskTests: XCTestCase {

    private let canvas = CGSize(width: 400, height: 300)
    /// Low and to the left, so a mask drawn upside down would miss it.
    private let hole = CGRect(x: 50, y: 40, width: 100, height: 80)
    private let feather: CGFloat = 40

    private func alpha(atX x: Int, y: Int) -> UInt8 {
        let image = GlassSpotlightMask.image(canvas: canvas, hole: hole, feather: feather)!
        let data = image.dataProvider!.data! as Data
        let row = image.height - 1 - y
        return data[row * image.bytesPerRow + x]
    }

    func testTheMiddleOfTheBoxIsClear() {
        XCTAssertEqual(alpha(atX: 100, y: 80), 0, "middle of the box, 40 pt in from every side")
    }

    /// 2026-12-10: everything outside the box is glass right up to its edge — an
    /// outward feather let the lines just above and below the box half-show.
    func testEverythingOutsideTheBoxIsGlassRightUpToItsEdge() {
        XCTAssertEqual(alpha(atX: 390, y: 290), 255, "far corner")
        XCTAssertEqual(alpha(atX: 100, y: 121), 255, "1 pt above the box")
        XCTAssertEqual(alpha(atX: 100, y: 38), 255, "1 pt below the box")
        XCTAssertEqual(alpha(atX: 151, y: 80), 255, "1 pt right of the box")
    }

    func testTheFeatherRampsInwardsFromTheEdge() {
        let edge = alpha(atX: 148, y: 80)    // 2 pt in from the right edge
        let near = alpha(atX: 142, y: 80)    // 8 pt in
        let mid = alpha(atX: 135, y: 80)     // 15 pt in
        XCTAssertGreaterThan(edge, near)
        XCTAssertGreaterThan(near, mid)
        XCTAssertGreaterThan(mid, 0)
        XCTAssertGreaterThan(edge, 200, "nearly glass at the edge")
    }

    func testABoxThinnerThanTwoFeathersClearsOnlyAlongItsMiddle() {
        XCTAssertEqual(GlassSpotlightMask.depth(hole: CGRect(x: 0, y: 0, width: 300, height: 30), feather: 20), 15)
        XCTAssertEqual(GlassSpotlightMask.depth(hole: hole, feather: 20), 20)
    }

    func testTheMaskIsTheCanvasSizeAtOnePixelAPoint() {
        let image = GlassSpotlightMask.image(canvas: canvas, hole: hole, feather: feather)!
        XCTAssertEqual(image.width, 400)
        XCTAssertEqual(image.height, 300)
    }

    /// The glass comes up only once the box covers 5% of its screen.
    func testRevealsAtFivePercentOfTheScreen() {
        let screen = CGRect(x: 1728, y: 37, width: 1920, height: 1080)   // 5% = 103 680 pt²
        XCTAssertFalse(GlassSpotlight.reveals(CGRect(x: 0, y: 0, width: 400, height: 250), on: screen))
        XCTAssertTrue(GlassSpotlight.reveals(CGRect(x: 0, y: 0, width: 432, height: 240), on: screen))
    }

    func testTheZoomedPicturesMaskIsTheExactComplement() {
        let glass = GlassSpotlightMask.image(canvas: canvas, hole: hole, feather: feather)!
        let picture = GlassSpotlightMask.image(canvas: canvas, hole: hole, feather: feather, inverted: true)!
        let g = glass.dataProvider!.data! as Data, p = picture.dataProvider!.data! as Data
        for (x, y) in [(100, 80), (390, 290), (148, 80), (135, 80), (60, 130)] {
            let row = glass.height - 1 - y
            let sum = Int(g[row * glass.bytesPerRow + x]) + Int(p[row * picture.bytesPerRow + x])
            XCTAssertEqual(sum, 255, accuracy: 2, "(\(x), \(y))")
        }
    }

    func testOnReleaseAnyBoxGetsItsGlassButAClickDoesNot() {
        XCTAssertTrue(GlassSpotlight.revealsOnRelease(CGRect(x: 0, y: 0, width: 20, height: 8)))
        XCTAssertFalse(GlassSpotlight.revealsOnRelease(CGRect(x: 0, y: 0, width: 0, height: 0)))
        XCTAssertFalse(GlassSpotlight.revealsOnRelease(CGRect(x: 0, y: 0, width: 300, height: 1)))
    }
}
