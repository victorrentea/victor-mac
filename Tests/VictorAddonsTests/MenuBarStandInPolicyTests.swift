import XCTest
@testable import VictorAddons

/// 🧠 Where the slot's stand-in goes when a slide show or a full-screen app takes the menu bar.
final class MenuBarStandInPolicyTests: XCTestCase {
    typealias D = MenuBarStandInPolicy.Display
    let retina: CGDirectDisplayID = 1, asus: CGDirectDisplayID = 2, dell: CGDirectDisplayID = 3

    /// The venue rig: Retina mirrored to the projector shows the slides, Presenter View
    /// on the ASUS — both get it: the Retina is where Victor looks (2026-12-10).
    func testRetinaGetsItEvenWhenProjected() {
        let ds = [D(id: retina, menuBarShown: false, projected: true, builtin: true),
                  D(id: asus, menuBarShown: false, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [retina, asus])
    }

    /// A venue projector PowerPoint broke out of the mirror: never there while the
    /// Retina carries it.
    func testBrokenOutProjectorIsLeftOut() {
        let projector: CGDirectDisplayID = 9
        let ds = [D(id: retina, menuBarShown: false, projected: false, builtin: true),
                  D(id: projector, menuBarShown: false, projected: true)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [retina])
        // The Retina keeps its bar: the projector still gets nothing.
        let barOnRetina = [D(id: retina, menuBarShown: true, projected: false, builtin: true),
                           D(id: projector, menuBarShown: false, projected: true)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(barOnRetina, systemHidesMenuBar: false), [])
    }

    func testNothingWhileEveryMenuBarIsThere() {
        let ds = [D(id: retina, menuBarShown: true, projected: false), D(id: asus, menuBarShown: true, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [])
    }

    /// An app that hides the menu bar outright (a slide show) hides it on every screen.
    func testSystemWideHideCountsForEveryScreen() {
        let ds = [D(id: retina, menuBarShown: true, projected: true, builtin: true),
                  D(id: asus, menuBarShown: true, projected: false), D(id: dell, menuBarShown: true, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: true), [retina, asus, dell])
    }

    /// Clamshell on a projector alone: nowhere else to put it, so on the projector —
    /// otherwise the countdown could not be paused.
    func testOnlyProjectedScreensLeftFallsBackToThem() {
        let ds = [D(id: dell, menuBarShown: false, projected: true)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [dell])
    }

    /// Chrome full screen on the Retina, the ASUS keeps its bar: the Retina gets it.
    func testFullScreenOnTheRetina() {
        let ds = [D(id: retina, menuBarShown: false, projected: false, builtin: true),
                  D(id: asus, menuBarShown: true, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [retina])
    }

    /// A native full-screen window on the DELL hides only the DELL's bar.
    func testOnlyTheBarlessScreen() {
        let ds = [D(id: retina, menuBarShown: true, projected: false), D(id: dell, menuBarShown: false, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [dell])
    }

    func testMenuBarWindowMustSitOnTheDisplaysTopEdge() {
        let display = CGRect(x: 1728, y: 0, width: 1920, height: 1080)
        XCTAssertTrue(MenuBarStandInPolicy.menuBarShown(menuBarWindows: [CGRect(x: 1728, y: 0, width: 1920, height: 24)], display: display))
        // Another display's bar.
        XCTAssertFalse(MenuBarStandInPolicy.menuBarShown(menuBarWindows: [CGRect(x: 0, y: 0, width: 1728, height: 33)], display: display))
        // Slid up above the edge, as when it auto-hides.
        XCTAssertFalse(MenuBarStandInPolicy.menuBarShown(menuBarWindows: [CGRect(x: 1728, y: -24, width: 1920, height: 24)], display: display))
        XCTAssertFalse(MenuBarStandInPolicy.menuBarShown(menuBarWindows: [], display: display))
    }

    func testWhatTheRoomSees() {
        XCTAssertTrue(MenuBarStandInPolicy.projected(builtin: true, inMirrorSet: true, knownExternal: false, sharing: false))
        XCTAssertFalse(MenuBarStandInPolicy.projected(builtin: true, inMirrorSet: false, knownExternal: false, sharing: false))
        XCTAssertTrue(MenuBarStandInPolicy.projected(builtin: true, inMirrorSet: false, knownExternal: false, sharing: true))
        XCTAssertFalse(MenuBarStandInPolicy.projected(builtin: false, inMirrorSet: false, knownExternal: true, sharing: true))
        // A venue projector PowerPoint broke out of the mirror.
        XCTAssertTrue(MenuBarStandInPolicy.projected(builtin: false, inMirrorSet: false, knownExternal: false, sharing: false))
    }

    func testFrameIsCentredOnTheSlotsCentre() {
        let screen = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let f = MenuBarStandInPolicy.frame(size: NSSize(width: 100, height: 26), centerFromRight: 300, screen: screen, barHeight: 24)
        XCTAssertEqual(f.midX, screen.maxX - 300)
        XCTAssertEqual(f.midY, screen.maxY - 12)
        // Never pushed off the screen's left edge.
        let narrow = MenuBarStandInPolicy.frame(size: NSSize(width: 100, height: 26), centerFromRight: 5000, screen: screen, barHeight: 24)
        XCTAssertEqual(narrow.minX, screen.minX)
    }
}
