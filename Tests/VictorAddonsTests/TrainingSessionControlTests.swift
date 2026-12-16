import XCTest
@testable import VictorAddons

final class TrainingSessionControlTests: XCTestCase {
    private typealias C = TrainingSessionControl

    func testFolderDatesFollowTheDaemonsRules() {
        XCTAssertTrue(C.covers("2026-12-16 AI@X", day: "2026-12-16"))
        XCTAssertTrue(C.covers("2026-12-16", day: "2026-12-16"))
        XCTAssertFalse(C.covers("2026-12-14..15 secure@Orange", day: "2026-12-16"))
        XCTAssertTrue(C.covers("2026-11-23..25 DistributedArch@DB", day: "2026-11-24"))
        XCTAssertTrue(C.covers("2026-09-4+9 T", day: "2026-09-09"))
        XCTAssertFalse(C.covers("2026-09-4+9 T", day: "2026-09-05"))
        XCTAssertTrue(C.covers("2026-08-31..1 T", day: "2026-09-01"))
        XCTAssertTrue(C.covers("2026-10-12+14..16 T", day: "2026-10-15"))
        XCTAssertFalse(C.covers("2026-10-12+14..16 T", day: "2026-10-13"))
        XCTAssertTrue(C.covers("2026-08-31..09-01 T", day: "2026-09-01"))
        XCTAssertTrue(C.covers("2026-12-31..2027-01-02 T", day: "2027-01-01"))
        XCTAssertTrue(C.covers("2026-12-31..01-02 T", day: "2027-01-02"))
        XCTAssertFalse(C.covers("2026-02-30 T", day: "2026-03-02"))
        XCTAssertFalse(C.covers("no date", day: "2026-12-16"))
    }

    func testResumeListPutsTodayFirstAndFoldsTheOldOnes() {
        let f = ["2026-12-20 C", "2026-12-15..16 B", "2026-12-10 A", "2026-12-09 Z"].map { C.Folder(name: $0) }
        let list = C.resumeList(f, day: "2026-12-16", recent: 2)
        XCTAssertEqual(list.today.map(\.name), ["2026-12-15..16 B"])
        XCTAssertEqual(list.recent.map(\.name), ["2026-12-20 C", "2026-12-10 A"])
        XCTAssertEqual(list.older.map(\.name), ["2026-12-09 Z"])
    }

    func testSessionName() {
        XCTAssertEqual(C.sessionName(date: "2026-12-16", topic: " AI@X "), "2026-12-16 AI@X")
        XCTAssertEqual(C.sessionName(date: "", topic: "AI"), "AI")
        XCTAssertEqual(C.sessionName(date: "2026-12-16", topic: "TDD/BDD"), "2026-12-16 TDD-BDD")
        XCTAssertNil(C.sessionName(date: "2026-12-16", topic: "  "))
    }

    func testParsing() {
        let folders = C.parseFolders(Data(#"{"folders":[{"name":"a","session_type":"talk"},{"name":"b","session_type":null}]}"#.utf8))
        XCTAssertEqual(folders, [.init(name: "a", isTalk: true), .init(name: "b")])
        let survey = C.parseSurvey(Data(#"{"active":true,"revealed":false,"results":[{"count":3},{"count":12}]}"#.utf8))
        XCTAssertEqual(survey, .init(active: true, revealed: false, answered: 12))
        XCTAssertNil(C.parseSurvey(Data("nope".utf8)))
    }

    func testResultsRowCarriesTheCountAndTheTick() {
        XCTAssertEqual(C.resultsTitle(.init(active: true, answered: 4)), "🤖 Show AI Survey results (4 answered)")
        XCTAssertTrue(C.resultsTitle(.init(active: true, revealed: true, answered: 4)).hasSuffix("✓"))
    }

    func testErrorTextPrefersTheDaemonsMessage() {
        let drive = Data(#"{"error":"gdrive_unavailable","message":"Please start Google Drive"}"#.utf8)
        XCTAssertEqual(C.errorText(status: 503, data: drive), "Please start Google Drive")
        XCTAssertEqual(C.errorText(status: 500, data: Data()), "The training assistant answered HTTP 500.")
    }
}
