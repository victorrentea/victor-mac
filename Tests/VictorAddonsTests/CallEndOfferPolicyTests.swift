import XCTest
@testable import VictorAddons

final class CallEndOfferPolicyTests: XCTestCase {
    func testZoomAndTeamsAreCallApps() {
        XCTAssertEqual(CallEndOfferPolicy.callApp("us.zoom.xos"), "us.zoom.xos")
        XCTAssertEqual(CallEndOfferPolicy.callApp("us.zoom.xos.Helper"), "us.zoom.xos")
        XCTAssertEqual(CallEndOfferPolicy.callApp("com.microsoft.teams2"), "com.microsoft.teams")
        XCTAssertEqual(CallEndOfferPolicy.callApp("com.microsoft.teams"), "com.microsoft.teams")
    }

    func testBrowsersAndOthersAreNot() {
        XCTAssertNil(CallEndOfferPolicy.callApp("com.google.Chrome"))
        XCTAssertNil(CallEndOfferPolicy.callApp("com.cisco.webexmeetingsapp"))
        XCTAssertNil(CallEndOfferPolicy.callApp(nil))
    }

    func testOnlyACallLongEnoughIsOffered() {
        XCTAssertTrue(CallEndOfferPolicy.shouldOffer(app: "us.zoom.xos", duration: 30 * 60))
        XCTAssertTrue(CallEndOfferPolicy.shouldOffer(app: "com.microsoft.teams", duration: 120))
        XCTAssertFalse(CallEndOfferPolicy.shouldOffer(app: "us.zoom.xos", duration: 40), "a mic test is no call")
        XCTAssertFalse(CallEndOfferPolicy.shouldOffer(app: nil, duration: 3600), "browser-only meeting")
    }

    func testText() {
        XCTAssertEqual(CallEndOfferPolicy.text(app: "us.zoom.xos"), "Zoom call ended · write the recap?")
        XCTAssertEqual(CallEndOfferPolicy.text(app: "com.microsoft.teams"), "Teams call ended · write the recap?")
    }
}
