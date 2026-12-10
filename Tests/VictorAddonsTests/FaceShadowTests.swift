import XCTest
@testable import VictorAddons

final class FaceShadowTests: XCTestCase {
    private let retina = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    func testStandardFrameSitsBottomRightAThirdWide16by9() {
        let r = FaceShadowFrame.standard.rect(on: retina)
        XCTAssertEqual(r.width, 576)
        XCTAssertEqual(r.height, 324)
        XCTAssertEqual(r.maxX, retina.maxX)
        XCTAssertEqual(r.minY, retina.minY, "Cocoa: bottom edge = minY")
    }

    func testRectFollowsAScreenNotAtTheOrigin() {
        let external = CGRect(x: 1728, y: -200, width: 2560, height: 1440)
        let r = FaceShadowFrame(width: 0.25, right: 0.1, bottom: 0.05).rect(on: external)
        XCTAssertEqual(r.width, 640)
        XCTAssertEqual(r.height, 360)
        XCTAssertEqual(r.maxX, external.maxX - 256)
        XCTAssertEqual(r.minY, external.minY + 72)
    }

    /// The numbers verified live on 2026-08-29: preview (1282,315 252×141), cut-out (1448,407 85×48).
    func testMeasuredFromZoomsPicker() throws {
        let f = try XCTUnwrap(FaceShadowFrame.measured(cutout: CGRect(x: 1448, y: 407, width: 85, height: 48),
                                                       preview: CGRect(x: 1282, y: 315, width: 252, height: 141)))
        XCTAssertEqual(f.width, 85.0 / 252, accuracy: 1e-9)
        XCTAssertEqual(f.right, 1.0 / 252, accuracy: 1e-9)
        XCTAssertEqual(f.bottom, 1.0 / 141, accuracy: 1e-9)
    }

    func testMeasuredRejectsADegeneratePreview() {
        XCTAssertNil(FaceShadowFrame.measured(cutout: CGRect(x: 0, y: 0, width: 10, height: 5),
                                              preview: .zero))
    }

    func testArrayRoundTripAndGarbage() {
        let f = FaceShadowFrame(width: 0.3, right: 0.01, bottom: 0.02)
        XCTAssertEqual(FaceShadowFrame(array: f.asArray), f)
        XCTAssertNil(FaceShadowFrame(array: [0.3, 0]))
        XCTAssertNil(FaceShadowFrame(array: [0, 0, 0]), "a zero-wide frame is not a frame")
        XCTAssertNil(FaceShadowFrame(array: nil))
    }

    func testShownOnlyWhileZoomSharesUnlessOffOrForced() {
        XCTAssertTrue(FaceShadowSettings.shouldShow(mode: .silhouette, zoomSharing: true, forced: nil))
        XCTAssertTrue(FaceShadowSettings.shouldShow(mode: .box, zoomSharing: true, forced: nil))
        XCTAssertFalse(FaceShadowSettings.shouldShow(mode: .silhouette, zoomSharing: false, forced: nil))
        XCTAssertFalse(FaceShadowSettings.shouldShow(mode: .off, zoomSharing: true, forced: nil))
        XCTAssertFalse(FaceShadowSettings.shouldShow(mode: .off, zoomSharing: true, forced: true),
                       "Off wins even over the test hook")
        XCTAssertTrue(FaceShadowSettings.shouldShow(mode: .box, zoomSharing: false, forced: true))
        XCTAssertFalse(FaceShadowSettings.shouldShow(mode: .box, zoomSharing: true, forced: false))
    }

    func testOutlineErodesInwardAndMirrors() throws {
        // A person filling the left half of the camera picture.
        let size = CGSize(width: 160, height: 90)
        let left = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 90))
        let mask = left.composited(over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)))
        var tune = FaceShadow.Tune()
        tune.size = size
        tune.inset = 0.1   // 9 px
        tune.glowSigma = 0
        let context = CIContext()

        let plain = try XCTUnwrap(FaceShadow.outline(mask: mask, tune: tune, context: context).0)
        XCTAssertGreaterThan(alpha(plain, x: 40, y: 45), 200)
        XCTAssertLessThan(alpha(plain, x: 76, y: 45), 40, "pulled in from the edge at x=80")
        XCTAssertLessThan(alpha(plain, x: 120, y: 45), 10)

        tune.mirror = true
        let flipped = try XCTUnwrap(FaceShadow.outline(mask: mask, tune: tune, context: context).0)
        XCTAssertLessThan(alpha(flipped, x: 40, y: 45), 10)
        XCTAssertGreaterThan(alpha(flipped, x: 120, y: 45), 200)
    }

    private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -y, width: image.width, height: image.height))
        return pixel[3]
    }
}
