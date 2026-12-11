import XCTest
@testable import VictorAddons

final class ScreenShareMenuPolicyTests: XCTestCase {
    func testNothingSharedNoItem() {
        XCTAssertNil(ScreenShareMenuPolicy.reason(externalScreens: 0, meetingAppRunning: false, sharing: false))
    }
    func testProjectorAloneShowsIt() {
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 1, meetingAppRunning: false, sharing: false), .external)
    }
    func testMeetingAppOutranksCable() {
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 2, meetingAppRunning: true, sharing: false), .meetingApp)
    }
    func testLiveShareOutranksEverything() {
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 0, meetingAppRunning: true, sharing: true), .sharing)
        // The share watch can see a share a moment after the app quit; still a share.
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 0, meetingAppRunning: false, sharing: true), .sharing)
    }
    func testTooltipCountsScreens() {
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 0, meetingAppRunning: false, sharing: false, virtualDesktopUp: true), .virtualDesktop)
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: 1, meetingAppRunning: true, sharing: false, virtualDesktopUp: true), .meetingApp)
        XCTAssertEqual(ScreenShareMenuPolicy.tooltip(.external, externalScreens: 1), "An external screen is connected")
        XCTAssertEqual(ScreenShareMenuPolicy.tooltip(.external, externalScreens: 2), "2 external screens are connected")
    }

    /// A projector mirroring the Retina has no `NSScreen` of its own, yet it is a
    /// second screen beside Victor: it must keep 📡 (and Arrange Monitors) on the bar.
    func testMirroredProjectorCountsAsExternal() {
        // Online list during a mirror: the Retina and the projector, one NSScreen between them.
        let mirrored = [(builtin: true, virtual: false), (builtin: false, virtual: false)]
        XCTAssertEqual(ScreenShareMenuPolicy.externalCount(mirrored), 1)
        XCTAssertEqual(ScreenShareMenuPolicy.reason(externalScreens: ScreenShareMenuPolicy.externalCount(mirrored),
                                                    meetingAppRunning: false, sharing: false), .external)
    }

    func testRetinaAloneAndTheVirtualScreenAreNotExternal() {
        XCTAssertEqual(ScreenShareMenuPolicy.externalCount([(builtin: true, virtual: false)]), 0)
        XCTAssertEqual(ScreenShareMenuPolicy.externalCount([(builtin: true, virtual: false), (builtin: false, virtual: true)]), 0)
        XCTAssertEqual(ScreenShareMenuPolicy.externalCount([(builtin: false, virtual: false), (builtin: false, virtual: false)]), 2)
    }

    func testSetupSaysWhereVictorIs() {
        let dell = "DELL S2421HN"
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: [dell, dell, dell], sharing: false), "Home")
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: [dell, dell, dell], sharing: true), "Home + Sharing")
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: ["EPSON PJ"], sharing: false), "Projecting")
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: ["ASUS MB166C", "EPSON PJ"], sharing: true), "Projecting + Asus + Sharing")
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: ["ASUS MB166C"], sharing: false), "Asus")
        // A screen with no name is not one of Victor's: a beamer.
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: [nil], sharing: false), "Projecting")
        XCTAssertEqual(ScreenShareMenuPolicy.setup(externalNames: [], sharing: true), "Sharing")
        XCTAssertNil(ScreenShareMenuPolicy.setup(externalNames: [], sharing: false))
    }
}
