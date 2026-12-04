import XCTest
@testable import VictorAddons

/// ☕ Where the countdown's stand-in goes when a slide show takes the menu bar.
final class MenuBarStandInPolicyTests: XCTestCase {
    typealias D = MenuBarStandInPolicy.Display
    let retina: CGDirectDisplayID = 1, asus: CGDirectDisplayID = 2, dell: CGDirectDisplayID = 3

    /// The venue rig: Retina mirrored to the projector shows the slides, Presenter View
    /// on the ASUS — only the ASUS gets it; the room never sees it over the slides.
    func testPresenterViewScreenGetsItNotTheProjectedSlides() {
        let ds = [D(id: retina, menuBarShown: false, projected: true), D(id: asus, menuBarShown: false, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [asus])
    }

    func testNothingWhileEveryMenuBarIsThere() {
        let ds = [D(id: retina, menuBarShown: true, projected: false), D(id: asus, menuBarShown: true, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: false), [])
    }

    /// An app that hides the menu bar outright (a slide show) hides it on every screen.
    func testSystemWideHideCountsForEveryScreen() {
        let ds = [D(id: retina, menuBarShown: true, projected: true), D(id: asus, menuBarShown: true, projected: false),
                  D(id: dell, menuBarShown: true, projected: false)]
        XCTAssertEqual(MenuBarStandInPolicy.screens(ds, systemHidesMenuBar: true), [asus, dell])
    }

    /// A show on the Retina alone: nowhere else to put it, so on the Retina — where the
    /// bar's own badge would be anyway.
    func testOnlyProjectedScreensLeftFallsBackToThem() {
        let ds = [D(id: retina, menuBarShown: false, projected: true)]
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

    func testFrameCopiesTheSlotsDistanceFromTheRightEdge() {
        let screen = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
        let f = MenuBarStandInPolicy.frame(size: NSSize(width: 100, height: 26), fromRight: 300, screen: screen, barHeight: 24)
        XCTAssertEqual(f.maxX, screen.maxX - 300)
        XCTAssertEqual(f.midY, screen.maxY - 12)
        // Never pushed off the screen's left edge.
        let narrow = MenuBarStandInPolicy.frame(size: NSSize(width: 100, height: 26), fromRight: 5000, screen: screen, barHeight: 24)
        XCTAssertEqual(narrow.minX, screen.minX)
    }
}
