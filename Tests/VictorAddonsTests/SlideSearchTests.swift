import XCTest
@testable import VictorAddons

/// 🔍 The slide half of Victor Search (⌘⌃3): the engine's answers, deck identity, navigation.
final class SlideSearchTests: XCTestCase {

    private func hit(_ slide: Int, grade: Int? = nil, score: Double? = nil, match: Double? = nil,
                     deck: String = "Architecture/Design Principles.pptx") -> SlideHit {
        SlideHit(deck: deck, path: "/decks/" + deck, slide: slide, score: score, grade: grade, match: match)
    }

    // MARK: 📜 A page at a time

    func testNoNextPageBeforeTheFirstAnswer() {
        XCTAssertNil(SlidePaging(first: 12).next)
    }

    func testAFullAnswerAsksOnePageMore() {
        var paging = SlidePaging(first: 12)
        paging.answered(12, asked: 12)
        XCTAssertEqual(paging.next, 36)
        paging.answered(36, asked: 36)
        XCTAssertEqual(paging.next, 60)
    }

    func testAShortAnswerIsTheEnd() {
        var paging = SlidePaging(first: 12)
        paging.answered(12, asked: 12)
        paging.answered(29, asked: 36)   // kafka: 29 were above the floor, then nothing
        XCTAssertTrue(paging.exhausted)
        XCTAssertNil(paging.next)
    }

    func testStopsAtTheEnginesCap() {
        var paging = SlidePaging(first: 24)
        paging.answered(490, asked: 490)
        XCTAssertEqual(paging.next, SlidePaging.most)
        paging.answered(SlidePaging.most, asked: SlidePaging.most)
        XCTAssertNil(paging.next)
    }

    func testNearTheEndMeansWithinAboutTwoRows() {
        XCTAssertTrue(SlidePaging.nearEnd(visibleBottom: 800, total: 1000))
        XCTAssertTrue(SlidePaging.nearEnd(visibleBottom: 1000, total: 1000))
        XCTAssertFalse(SlidePaging.nearEnd(visibleBottom: 400, total: 1000))
    }

    func testTheHookAsksForMore() {
        XCTAssertEqual(SlideSearch.Action(rawValue: "more"), .more)
    }

    // MARK: What the server answers

    func testDecodesTheServersAnswer() throws {
        let json = """
        [{"deck": "Architecture/Event-Driven Architectures (EDA).pptx", "path": "/d/EDA.pptx", "slide": 58,
          "title": "", "text": "Kafka Tutorial", "desc": "", "hidden": true, "score": 0.411, "grade": 3,
          "match": 1.0, "thumb": "/t/58.jpg"}]
        """
        let hits = try XCTUnwrap(SlideSearch.decode(Data(json.utf8), status: 200))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].deckName, "Event-Driven Architectures (EDA)")
        XCTAssertEqual(hits[0].caption, "Event-Driven Architectures (EDA) #58")
        XCTAssertEqual(hits[0].hidden, true)
        XCTAssertEqual(hits[0].tier, 3)
        XCTAssertEqual(hits[0].strength, 1)
        XCTAssertEqual(hits[0].thumb, "/t/58.jpg")
    }

    func testAnOlderServerWithoutGradeAndMatchStillDecodes() throws {
        let hits = try XCTUnwrap(SlideSearch.decode(Data(#"[{"deck":"a.pptx","path":"/a.pptx","slide":1,"score":0.3}]"#.utf8),
                                                    status: 200))
        XCTAssertEqual(hits[0].tier, 2)
        XCTAssertEqual(hits[0].strength, 0.5, accuracy: 0.001)
    }

    func testNotAnAnswerIsNilSoThePanelSaysStarting() {
        XCTAssertNil(SlideSearch.decode(nil, status: nil))                       // connection refused
        XCTAssertNil(SlideSearch.decode(Data("[]".utf8), status: 503))           // still loading
        XCTAssertNil(SlideSearch.decode(Data("<html>".utf8), status: 200))
        XCTAssertEqual(SlideSearch.decode(Data("[]".utf8), status: 200), [])     // a real "nothing matches"
    }

    // MARK: Tiers and the match bar

    func testTierComesFromGradeClampedOrIsCutFromScore() {
        XCTAssertEqual(hit(1, grade: 3).tier, 3)
        XCTAssertEqual(hit(1, grade: 7).tier, 3)
        XCTAssertEqual(hit(1, grade: 0).tier, 1)
        XCTAssertEqual(hit(1, grade: 1, score: 0.9).tier, 1, "grade wins over score")
        XCTAssertEqual(hit(1, score: 0.45).tier, 3)
        XCTAssertEqual(hit(1, score: 0.44).tier, 2)
        XCTAssertEqual(hit(1, score: 0.3).tier, 2)
        XCTAssertEqual(hit(1, score: 0.29).tier, 1)
        XCTAssertEqual(hit(1).tier, 1)
    }

    func testStrengthIsMatchClampedOrScoreOverPointSix() {
        XCTAssertEqual(hit(1, match: 0.4).strength, 0.4)
        XCTAssertEqual(hit(1, match: 1.7).strength, 1)
        XCTAssertEqual(hit(1, match: -1).strength, 0)
        XCTAssertEqual(hit(1, score: 0.9).strength, 1)
        XCTAssertEqual(hit(1).strength, 0)
    }

    // MARK: The query

    func testTwoCharactersOrMoreAreAsked() {
        XCTAssertNil(SlideSearch.query(typed: ""))
        XCTAssertNil(SlideSearch.query(typed: " k "))
        XCTAssertEqual(SlideSearch.query(typed: "  uber eats "), "uber eats")
    }

    func testSearchURLEncodesPlusAndSpaces() throws {
        let url = try XCTUnwrap(SlideSearch.searchURL(base: "http://127.0.0.1:55131", query: "c++ & kafka"))
        XCTAssertEqual(url.absoluteString, "http://127.0.0.1:55131/search?q=c%2B%2B%20%26%20kafka&k=12")
    }

    // MARK: Which open deck is the picked one

    func testTheSameFileUnderTwoPathsIsOneDeck() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("slide-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = dir.appendingPathComponent("My Drive"), alias = dir.appendingPathComponent("CloudStorage")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let deck = real.appendingPathComponent("Deck.pptx"), other = real.appendingPathComponent("Other.pptx")
        try Data("a".utf8).write(to: deck)
        try Data("a".utf8).write(to: other)
        let viaAlias = alias.appendingPathComponent("Deck.pptx").path

        XCTAssertTrue(SlideSearch.sameFile(deck.path, viaAlias))
        XCTAssertFalse(SlideSearch.sameFile(deck.path, other.path), "same bytes, another file")
        XCTAssertFalse(SlideSearch.sameFile(deck.path, dir.appendingPathComponent("gone.pptx").path))
        XCTAssertTrue(SlideSearch.sameFile("/nowhere/x.pptx", "/nowhere/x.pptx"), "same spelling needs no disk")
        XCTAssertEqual(SlideSearch.openDeck(["", other.path, viaAlias], matching: deck.path), viaAlias,
                       "PowerPoint's own spelling is what its window is found by")
        XCTAssertNil(SlideSearch.openDeck([other.path, "Presentation1"], matching: deck.path))
    }

    // MARK: Navigation scripts

    func testGoToScriptQuotesTheDeckName() {
        let script = SlideNavigator.goToSlideScript(deck: #"/d/My "best" deck\x.pptx"#, slide: 7)
        XCTAssertTrue(script.contains(#"is "/d/My \"best\" deck\\x.pptx" then"#))
        XCTAssertTrue(script.contains("set vSlide to 7"))
        XCTAssertFalse(script.contains("slide show"), "never a slide show")
    }

    func testVerdictSaysWhereItLanded() {
        XCTAssertTrue(SlideNavigator.verdict(landed: 3, wanted: 3, deck: "/d.pptx").ok)
        let short = SlideNavigator.verdict(landed: 12, wanted: 40, deck: "/d.pptx")
        XCTAssertFalse(short.ok)
        XCTAssertEqual(short.message, "wanted slide 40, landed on 12 of /d.pptx")
    }

    // MARK: Decks by name

    private let manifest = """
    {"Architecture/Event-Driven Architectures (EDA).pptx": {"size": 1, "mtime": 1},
     "Architecture/Microservices.pptx": {"size": 1, "mtime": 1},
     "AI/Agentic Engineering.pptx": {"size": 1, "mtime": 1},
     "JPA/JPA.pptx": {"size": 1, "mtime": 1}}
    """.data(using: .utf8)!

    func testTheManifestGivesEveryDeckByNameUnderTheRoot() {
        let decks = DeckIndex.decks(manifest: manifest, root: "/Drive/Cursuri")
        XCTAssertEqual(decks.map(\.name), ["AI/Agentic Engineering", "Architecture/Event-Driven Architectures (EDA)",
                                           "Architecture/Microservices", "JPA/JPA"].map { ($0 as NSString).lastPathComponent })
        XCTAssertEqual(decks.first?.path, "/Drive/Cursuri/AI/Agentic Engineering.pptx")
        XCTAssertEqual(DeckIndex.decks(manifest: Data("nope".utf8), root: "/r"), [])
    }

    func testDecksAreFoundByTheStartOfAWordOrInitialsFromTwoLetters() {
        let decks = DeckIndex.decks(manifest: manifest, root: "/r")
        func names(_ q: String) -> [String] { DeckIndex.rank(query: q, decks: decks, usage: AppUsage()).map(\.app.name) }
        XCTAssertEqual(names("micro"), ["Microservices"])
        XCTAssertEqual(names("driven"), ["Event-Driven Architectures (EDA)"])
        XCTAssertEqual(names("eda"), ["Event-Driven Architectures (EDA)"])
        XCTAssertEqual(names("ae"), ["Agentic Engineering"])           // initials
        XCTAssertEqual(names("m"), [])                                  // one letter: nothing
        XCTAssertEqual(names("ervic"), [])                              // inside a word: no
        XCTAssertTrue(DeckIndex.isDeck("/r/JPA/JPA.pptx"))
        XCTAssertFalse(DeckIndex.isDeck("/Applications/Microsoft PowerPoint.app"))
    }
}
