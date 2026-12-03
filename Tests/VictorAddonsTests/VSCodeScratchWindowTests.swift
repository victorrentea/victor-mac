import XCTest
@testable import VictorAddons

final class VSCodeScratchWindowTests: XCTestCase {
    func testFolderlessTitleStartsWithTheBranchMark() {
        XCTAssertTrue(VSCodeScratchWindow.isFolderless(title: "⑂ — Untitled-148●"))
        XCTAssertTrue(VSCodeScratchWindow.isFolderless(title: "⑂"))
        XCTAssertFalse(VSCodeScratchWindow.isFolderless(title: "petclinic — ⑂ db26dec — Backend security scan"))
        XCTAssertFalse(VSCodeScratchWindow.isFolderless(title: "petclinic-plugins — ⑂ codelab26nov"))
        XCTAssertFalse(VSCodeScratchWindow.isFolderless(title: ""))
    }

    let retina = CGRect(x: 0, y: 38, width: 1512, height: 944)

    func testWindowOnAnotherScreenIsCentredOnTheRetinaKeepingItsSize() {
        let r = VSCodeScratchWindow.placement(window: CGRect(x: 2000, y: -900, width: 800, height: 600), area: retina)
        XCTAssertEqual(r, CGRect(x: 356, y: 210, width: 800, height: 600))
    }

    func testWindowAlreadyOnTheRetinaStaysPut() {
        let w = CGRect(x: 100, y: 60, width: 800, height: 600)
        XCTAssertEqual(VSCodeScratchWindow.placement(window: w, area: retina), w)
    }

    func testTooBigWindowIsClampedIntoTheRetina() {
        let r = VSCodeScratchWindow.placement(window: CGRect(x: 1600, y: 0, width: 2500, height: 1400), area: retina)
        XCTAssertEqual(r, retina)
    }
}
