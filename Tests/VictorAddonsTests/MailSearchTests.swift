import XCTest
@testable import VictorAddons

/// 📧 Victor Search's mail mode (⌘1): the engine's answer, the row's date, what is drawn bold,
/// where the rows go. Every row here is invented — no real mail in a fixture.
final class MailSearchTests: XCTestCase {
    private let contract = #"""
    [{"thread":"1800000000000000011","subject":"Kafka workshop — dates for March","from":"John Smith","date":"2026-11-30",
      "snippet":"John Smith: …we could do the Kafka workshop on the 12th…","labels":["Inbox"],
      "messages":3,"attachment":true,"score":0.0,"grade":2,"match":0.57,
      "url":"https://mail.google.com/mail/u/0/#all/18fae27693b4000b"},
     {"thread":"1800000000000000012","subject":"","from":"","date":"2025-01-02T09:05:00Z","snippet":"invoice attached","url":"https://mail.google.com/mail/u/0/#all/x"}]
    """#

    func testDecodesTheContract() throws {
        guard case .hits(let hits)? = MailSearch.decode(Data(contract.utf8), status: 200) else { return XCTFail("not hits") }
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[0].subject, "Kafka workshop — dates for March")
        XCTAssertEqual(hits[0].messages, 3)
        XCTAssertEqual(hits[0].attachment, true)
        XCTAssertEqual(hits[0].tier, 2)
        XCTAssertEqual(hits[0].url, "https://mail.google.com/mail/u/0/#all/18fae27693b4000b")
        XCTAssertEqual(hits[0].detail, "John Smith · …we could do the Kafka workshop on the 12th…", "the sender is said once")
        XCTAssertEqual(hits[1].tier, 1, "no grade: a long shot")
        XCTAssertEqual(hits[1].detail, "invoice attached", "no sender: the snippet alone")
        XCTAssertNil(hits[1].attachment)
    }

    func testNoIndexIsAnAnswerOfItsOwnAndSilenceIsNot() {
        XCTAssertEqual(MailSearch.decode(Data(#"{"error": "no mail index yet (slide-search mail index --mbox …)"}"#.utf8), status: 503), .noIndex,
                       "the engine is up, the index is not built: one quiet line, no retry storm")
        XCTAssertNil(MailSearch.decode(nil, status: nil), "connection refused: the engine is starting")
        XCTAssertNil(MailSearch.decode(Data("<html>".utf8), status: 200))
        XCTAssertNil(MailSearch.decode(Data("[]".utf8), status: 500))
        XCTAssertEqual(MailSearch.decode(Data("[]".utf8), status: 200), .hits([]), "a real nothing-found")
        XCTAssertEqual(SlideNote.mailNoIndex.text, "Mail index is not built yet")
        XCTAssertFalse(SlideNote.mailNoIndex.spins)
        XCTAssertTrue(SlideNote.mailStarting.spins)
    }

    func testSearchURLAsksTheSlidesEngineForThirty() {
        XCTAssertEqual(MailSearch.searchURL(base: "http://127.0.0.1:55131", query: "from:john has:attachment c++")?.absoluteString,
                       "http://127.0.0.1:55131/mail-search?q=from:john%20has:attachment%20c%2B%2B&k=30")
    }

    // MARK: The date at the right of a row

    private var bucharest: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        return c
    }
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        bucharest.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testTodayIsATimeThisYearADayOlderAMonth() {
        let now = at(2026, 12, 12, 22, 30)
        XCTAssertEqual(MailSearch.dateLabel("2026-12-12T07:05:00Z", now: now, calendar: bucharest), "09:05", "today: the time, local")
        XCTAssertEqual(MailSearch.dateLabel("2026-12-12", now: now, calendar: bucharest), "Today", "today, but the engine gave a day only")
        XCTAssertEqual(MailSearch.dateLabel("2026-11-30", now: now, calendar: bucharest), "30 Nov")
        XCTAssertEqual(MailSearch.dateLabel("2026-01-02", now: now, calendar: bucharest), "2 Jan")
        XCTAssertEqual(MailSearch.dateLabel("2025-12-31", now: now, calendar: bucharest), "Dec 2025")
        XCTAssertEqual(MailSearch.dateLabel("2019-03-07T10:00:00", now: now, calendar: bucharest), "Mar 2019")
        XCTAssertEqual(MailSearch.dateLabel("last week", now: now, calendar: bucharest), "last week", "unreadable: shown as given")
        XCTAssertEqual(MailSearch.dateLabel("2026-12-11T23:30:00+02:00", now: now, calendar: bucharest), "11 Dec", "yesterday evening is not today")
    }

    // MARK: What is drawn bold

    func testTheTypedWordsAreBoldTheFiltersAreNot() {
        XCTAssertEqual(MailSearch.words(of: "Kafka from:john has:attachment 2025 workshop"), ["kafka", "workshop"])
        XCTAssertEqual(MailSearch.words(of: "from:ana 2024"), [], "filters only: nothing to embolden")
        XCTAssertEqual(MailSearch.words(of: "invoice 12345"), ["invoice", "12345"], "a number that is not a year is a word")
        let subject = "Kafka workshop — dates for March"
        let ranges = NotesSearch.emphasis(in: subject, words: MailSearch.words(of: "KAFKA from:john work"))
        XCTAssertEqual(ranges.map { (subject as NSString).substring(with: $0) }, ["Kafka", "work"])
    }

    // MARK: Where the rows go

    func testMailRowsAreSpotlightsTwoLineRows() {
        let layout = SearchLayout(apps: 0, mail: 3, slides: [], note: false)
        XCTAssertEqual(layout.mailRows.count, 3)
        XCTAssertEqual(layout.mailRows[0], CGRect(x: 10, y: SearchLayout.pad, width: 620, height: 56))
        XCTAssertEqual(layout.mailRows[1].minY, layout.mailRows[0].maxY)
        XCTAssertTrue(layout.dividers.isEmpty)
        XCTAssertEqual(layout.height, 2 * SearchLayout.pad + 3 * 56)
        XCTAssertEqual(SearchLayout(apps: 0, mail: 30, slides: [], note: false).mailRows.count, 30, "thirty asked: the panel scrolls")
        let withLine = SearchLayout(apps: 0, mail: 2, slides: [], note: true)
        XCTAssertGreaterThan(withLine.note!.minY, withLine.mailRows[1].maxY, "the Loading… line goes under the rows")
    }

    func testArrowsWalkTheMailRowsAndTheFirstIsPreselected() {
        let layout = SearchLayout(apps: 0, mail: 3, slides: [], note: false)
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [], mail: 3, slides: 0), .mail(0))
        XCTAssertEqual(layout.move(from: .mail(0), dx: 0, dy: 1), .mail(1))
        XCTAssertEqual(layout.move(from: .mail(2), dx: 0, dy: 1), .mail(2))
        XCTAssertEqual(layout.move(from: .mail(0), dx: 0, dy: -1), .mail(0))
        XCTAssertNil(layout.move(from: .mail(1), dx: 1, dy: 0), "←/→ stay with the text")
        XCTAssertEqual(layout.hit(at: CGPoint(x: 300, y: layout.mailRows[2].midY)), .mail(2))
        XCTAssertEqual(layout.rect(of: .mail(1)), layout.mailRows[1])
    }

    func testTheSenderIsNotSaidTwice() {
        func hit(from: String, snippet: String) -> MailHit {
            MailHit(thread: "1", subject: "s", from: from, date: "2026-01-01", snippet: snippet, url: "https://example.invalid")
        }
        XCTAssertEqual(hit(from: "Ana Pop", snippet: "Ana Pop: see the offer").detail, "Ana Pop · see the offer")
        XCTAssertEqual(hit(from: "Ana Pop", snippet: "Dan Ilie: see the offer").detail, "Ana Pop · Dan Ilie: see the offer", "another message of the thread matched")
        XCTAssertEqual(hit(from: "Ana Pop", snippet: "Ana Pop:").detail, "Ana Pop")
        XCTAssertEqual(hit(from: "Ana", snippet: "Anagram of the day").detail, "Ana · Anagram of the day")
    }

    func testTenRowsShowTheRestScroll() {
        let thirty = SearchLayout(apps: 0, mail: 30, slides: [], note: false).height
        let tenRows = 2 * SearchLayout.pad + 10 * SearchLayout.rowHeight
        XCTAssertEqual(SearchPlacement.visible(results: thirty, mode: .mail), tenRows)
        XCTAssertEqual(SearchPlacement.visible(results: SearchLayout(apps: 0, mail: 4, slides: [], note: false).height, mode: .mail),
                       2 * SearchLayout.pad + 4 * SearchLayout.rowHeight, "fewer than ten: as tall as they are")
        XCTAssertEqual(SearchPlacement.visible(results: 0, mode: .mail), 0)
        XCTAssertEqual(SearchPlacement.visible(results: 1500, mode: .slides), 1500, "the other modes grow to the screen's bottom")
        XCTAssertEqual(SearchPlacement.visible(results: 1500, mode: .all), 1500)
    }

    func testAPreviewsStubEngineIsOnThisMacOnly() {
        XCTAssertEqual(MailSearch.stubBase("http://127.0.0.1:55199"), "http://127.0.0.1:55199")
        for bad in ["http://example.com:80", "https://127.0.0.1:55199", "http://127.0.0.1", "http://127.0.0.1:55199/x",
                    "http://127.0.0.1:55199?q=1", "http://127.0.0.1.evil.com:80", "file:///tmp/x", ""] {
            XCTAssertNil(MailSearch.stubBase(bad), bad)
        }
    }

    // MARK: Contrast (the panel's floor: 4.5:1 over black, grey and white backdrops)

    func testADimLineHoldsTheFloorOnTheGlassAndOnAPlate() {
        func alpha(_ c: NSColor) -> Double { Double(c.alphaComponent) }
        let plateAlpha = alpha(SpotlightLook.plate(true))
        for b in [0.0, 64, 128, 192, 255] {
            let interior = SpotlightLook.interior(overBackdrop: b, expanded: true)
            for (name, strength) in [("glass", 0.0), ("hover", 0.45), ("selection", 1.0)] {
                let ground = SpotlightLook.blended(alpha: plateAlpha * strength, on: interior)
                let ink = SearchResultsView.mailDim(dark: true, onPlate: strength > 0)
                let text = SpotlightLook.blended(alpha: alpha(ink), on: ground)
                XCTAssertGreaterThanOrEqual(SpotlightLook.contrast(text, ground), 4.5, "date / sender / snippet on the \(name) over \(b)")
            }
        }
        // why not the 84% white everywhere:
        let plate = SpotlightLook.blended(alpha: plateAlpha, on: SpotlightLook.interior(overBackdrop: 255, expanded: true))
        XCTAssertLessThan(SpotlightLook.contrast(SpotlightLook.blended(alpha: alpha(SpotlightLook.secondary(true)), on: plate), plate), 4.5)
    }

    func testTheNoIndexLineIsNotAnErrorOfTheEngine() {
        XCTAssertNotEqual(SlideNote.mailNoIndex, .mailStarting)
        XCTAssertEqual(SlideNote.mailStarting.text, "Mail search is starting…")
        XCTAssertEqual(SearchMode.mail.category?.title, "Mail", "the placeholder: Search Mail")
        XCTAssertTrue(SearchMode.badges.first?.mode == .mail, "the Gmail badge is the one ⌘1 lights")
    }

    func testMailShowsOnlyInItsOwnMode() {
        XCTAssertTrue(SearchMode.mail.shows(.mail))
        XCTAssertFalse(SearchMode.all.shows(.mail), "never in the default list")
        XCTAssertFalse(SearchMode.notes.shows(.mail) || SearchMode.slides.shows(.mail))
        XCTAssertEqual(SearchMode.mail.category?.digit, 1)
        XCTAssertEqual(MailSearch.hitsAsked, 30)
    }

    func testMailOlderThanTwelveMonthsIsOld() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-13T12:00:00Z")!
        XCTAssertTrue(MailSearch.isOld("2025-12-12", now: now, calendar: utc))
        XCTAssertFalse(MailSearch.isOld("2025-12-14", now: now, calendar: utc))
        XCTAssertFalse(MailSearch.isOld("2026-11-30", now: now, calendar: utc))
        XCTAssertFalse(MailSearch.isOld("not a date", now: now, calendar: utc))
    }
}
