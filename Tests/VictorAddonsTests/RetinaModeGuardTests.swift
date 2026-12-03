import XCTest
@testable import VictorAddons

/// 2026-12-03: a Zoom share switched the projector-mirrored Retina to 1728×1117, the
/// Retina+TV mirror set became the main display, and PowerPoint then put Presenter View
/// on the room's screen. Two decisions keep that from coming back.
final class RetinaModeGuardTests: XCTestCase {

    // MARK: - Who may change the Retina's mode

    func testNoProjectorLeavesTheRetinaToTheShareAndRefreshSwitches() {
        XCTAssertFalse(RetinaModeGuard.projectorOwnsRetina(projectorAttached: false, retinaMirrored: false))
    }

    /// The incident itself: mirrored to the room TV.
    func testAMirroredRetinaBelongsToTheProjector() {
        XCTAssertTrue(RetinaModeGuard.projectorOwnsRetina(projectorAttached: true, retinaMirrored: true))
    }

    /// PowerPoint's mirror break, the un-mirror probe, the hot-plug debounce: the projector
    /// is there but not mirroring for a moment — a share starting then must not switch.
    func testAnAttachedProjectorOwnsTheRetinaEvenWhileTheMirrorIsBroken() {
        XCTAssertTrue(RetinaModeGuard.projectorOwnsRetina(projectorAttached: true, retinaMirrored: false))
    }

    /// The mirror is seen before the arrangement has named the new display.
    func testAMirrorAloneIsEnough() {
        XCTAssertTrue(RetinaModeGuard.projectorOwnsRetina(projectorAttached: false, retinaMirrored: true))
    }

    func testOnlyHiDPIModesAreWorthGivingBack() {
        XCTAssertTrue(RetinaModeGuard.isRestorable(width: 1728, pixelWidth: 3456))   // Default
        XCTAssertTrue(RetinaModeGuard.isRestorable(width: 1512, pixelWidth: 3024))   // a scaled mode
        XCTAssertFalse(RetinaModeGuard.isRestorable(width: 1920, pixelWidth: 1920))  // the projector's 1080p
    }

    // MARK: - Putting the ASUS back as main

    private func needed(scene: Bool = true, asus: Bool = true, mirror: Bool = true,
                        asusMain: Bool = false, since: TimeInterval? = nil) -> Bool {
        ProjectorMainRepair.needed(projectorScene: scene, asusPresent: asus, projectorMirrorsRetina: mirror,
                                   asusIsMain: asusMain, secondsSinceLastRepair: since)
    }

    /// 17:30:15 that day: same monitors, mirror intact, Retina main — repaired now.
    func testRepairsWhenTheMirroredRetinaTookMainFromTheAsus() {
        XCTAssertTrue(needed())
    }

    func testNothingToRepairWhileTheAsusIsMain() {
        XCTAssertFalse(needed(asusMain: true))
    }

    /// PowerPoint broke the mirror for its show: fighting it looped on 2026-10-29.
    func testLeavesABrokenMirrorAlone() {
        XCTAssertFalse(needed(mirror: false))
    }

    /// Projector without the ASUS: the Retina being main is the target layout.
    func testWithoutTheAsusTheRetinaIsMeantToBeMain() {
        XCTAssertFalse(needed(asus: false))
    }

    func testAtHomeNothingIsRepaired() {
        XCTAssertFalse(needed(scene: false))
    }

    func testOneRepairPerTenSeconds() {
        XCTAssertFalse(needed(since: 3))
        XCTAssertTrue(needed(since: ProjectorMainRepair.minInterval))
    }
}
