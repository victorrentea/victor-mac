import XCTest
@testable import VictorAddons

final class FaceShadowTests: XCTestCase {
    private let retina = CGRect(x: 0, y: 0, width: 1728, height: 1117)

    func testCanvasIsTheScreenFittedIn16by9() {
        let c = FaceShadowFrame.canvas(around: retina)
        XCTAssertEqual(c.height, 1117)
        XCTAssertEqual(c.width, 1117 * 16 / 9, accuracy: 0.001)
        XCTAssertEqual(c.midX, retina.midX, accuracy: 0.001)
        let wide = CGRect(x: 0, y: 0, width: 2560, height: 1080)
        XCTAssertEqual(FaceShadowFrame.canvas(around: wide).height, 1440)
    }

    /// Zoom's frame is a third of the *canvas*, so on the 1.55 Retina it reaches past the right edge.
    func testStandardFrameOverhangsTheRetinaLikeZooms() {
        let r = FaceShadowFrame.standard.rect(on: retina)
        XCTAssertEqual(r.width, (1117 * 16 / 9 / 3).rounded())
        XCTAssertEqual(r.height, (r.width * 9 / 16).rounded())
        XCTAssertEqual(r.maxX, (retina.midX + 1117 * 16 / 9 / 2).rounded(), accuracy: 1)
        XCTAssertGreaterThan(r.maxX, retina.maxX + 100)
        XCTAssertEqual(r.minY, retina.minY, "Cocoa: bottom edge = minY")
    }

    /// The fit of 2026-12-10: Zoom's composite in a 1187.6×668 canvas, frame x=775.5 y=436.2 w=409.1.
    func testCalibratedFrameFromTheCompositeLandsWhereZoomDrewIt() {
        let f = FaceShadowFrame(width: 409.1 / 1187.6, right: (1187.6 - 775.5 - 409.1) / 1187.6,
                                bottom: (668 - 436.2 - 409.1 * 9 / 16) / 668)
        let screen = CGRect(x: 0, y: 0, width: 1033, height: 668)   // the share, in the same pixels
        let r = f.rect(on: screen)
        let canvasMinX = screen.midX - 1187.6 / 2
        XCTAssertEqual(r.minX, (canvasMinX + 775.5).rounded(), accuracy: 1)
        XCTAssertEqual(r.width, 409, accuracy: 1)
        XCTAssertEqual(r.minY, (668 - 436.2 - 230.1).rounded(), accuracy: 1)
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

    /// 2026-12-11: a `box` left stored by the old submenu drew a rectangle under a
    /// ticked "Show Silhouette" row, and no menu click could bring the outline back.
    func testStoredBoxReadsAsSilhouetteAndBoxIsNeverStored() {
        let key = FaceShadowSettings.modeKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key); FaceShadowSettings.mode = .silhouette }

        FaceShadowSettings.mode = .silhouette
        UserDefaults.standard.set("box", forKey: key)
        XCTAssertEqual(FaceShadowSettings.mode, .silhouette)

        FaceShadowSettings.mode = .box
        XCTAssertEqual(FaceShadowSettings.mode, .box, "the test hook still gets its box")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "silhouette", "but it is never stored")

        FaceShadowSettings.mode = .off
        XCTAssertEqual(FaceShadowSettings.mode, .off)
        FaceShadowSettings.mode = .silhouette
        XCTAssertEqual(FaceShadowSettings.mode, .silhouette)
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

final class CutoutGeometryTests: XCTestCase {
    private let picker = CGRect(x: 1282, y: 315, width: 252, height: 141)

    /// The picker placement of 2026-12-10: AX 85×49 at 1 pt short = real 87×51, flush —
    /// taller than 16:9, so Zoom fitted the video with a band under Victor (2–3 px of 668).
    func testTheOldPlacementWasFlushButTooTall() {
        let ax = CGRect(x: picker.maxX - 1 - 85, y: picker.maxY - 1 - 49, width: 85, height: 49)
        let real = CutoutGeometry.realFrame(ax)
        XCTAssertEqual(real.maxX, picker.maxX)
        XCTAssertEqual(real.maxY, picker.maxY)
        XCTAssertFalse(CutoutGeometry.fillsHeight(real))
        let video = CutoutGeometry.videoRect(in: real)
        XCTAssertLessThan(video.maxY, real.maxY, "the band under Victor")
        XCTAssertFalse(CutoutGeometry(preview: picker, videoFraction: 1.0 / 3).isPlaced(real))
    }

    /// The live trim: real 133×66 in the 380×214 mid-share preview — 0 px under Victor.
    func testAWiderFrameFillsTheHeightAndSitsOnTheEdge() {
        let real = CGRect(x: 2032, y: 330, width: 133, height: 66)
        XCTAssertTrue(CutoutGeometry.fillsHeight(real))
        let video = CutoutGeometry.videoRect(in: real)
        XCTAssertEqual(video.maxY, real.maxY)
        XCTAssertEqual(video.height, 66)
        XCTAssertEqual(video.midX, real.midX, accuracy: 0.001)
    }

    func testTheGoalIsPlacedAndKeepsTheVideoAThird() {
        let goal = CutoutGeometry(preview: picker, videoFraction: 1.0 / 3)
        XCTAssertEqual(goal.videoSize.width, 84, accuracy: 0.001)
        XCTAssertEqual(goal.frameSize.height, 84 * 9 / 16, accuracy: 0.001)
        XCTAssertGreaterThan(goal.frameSize.width * 9 / 16, goal.frameSize.height + 0.25)
        // The real frame for the goal, in whole points as AX reads them (AX: 86×45, 1 pt inside).
        let real = CutoutGeometry.realFrame(CGRect(x: picker.maxX - 87, y: picker.maxY - 46, width: 86, height: 45))
        XCTAssertEqual(real.size, CGSize(width: 88, height: 47))
        XCTAssertTrue(goal.isPlaced(real), "\(real)")
        XCTAssertFalse(goal.isPlaced(real.offsetBy(dx: -2, dy: 0)), "2 pt off the right edge")
        XCTAssertFalse(goal.isPlaced(real.offsetBy(dx: 0, dy: -2)), "2 pt above the bottom edge")
    }
}

final class ZoomAudioMaxTests: XCTestCase {
    func testZoomsOwnShareSoundDeviceIsNeverRaised() {
        XCTAssertTrue(ZoomAudioMax.isOwnedByZoom("ZoomAudioDevice"))
        XCTAssertFalse(ZoomAudioMax.isOwnedByZoom("MacBook Pro Speakers"))
        XCTAssertFalse(ZoomAudioMax.isOwnedByZoom("Elgato Wave XLR"))
    }
}
