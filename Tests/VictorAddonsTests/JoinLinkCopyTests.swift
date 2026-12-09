import XCTest
@testable import VictorAddons

final class JoinLinkCopyTests: XCTestCase {
    func testShownLinkGetsHttps() {
        XCTAssertEqual(JoinLinkBanner.copyableUrl("interact.victorrentea.ro/3cjyir"),
                       "https://interact.victorrentea.ro/3cjyir")
    }

    func testLinkWithSchemeIsKept() {
        XCTAssertEqual(JoinLinkBanner.copyableUrl("http://localhost:8000/x"), "http://localhost:8000/x")
        XCTAssertEqual(JoinLinkBanner.copyableUrl("HTTPS://a.ro"), "HTTPS://a.ro")
    }
}
