import XCTest
@testable import VictorAddons

/// 📅 Which Google Calendar events get a pill, and when, headless.
final class CalendarReminderPolicyTests: XCTestCase {
    private typealias P = CalendarReminderPolicy

    private let sample = """
    Refreshing expired OAuth token...
    {"events":[
      {"id":"a","summary":"Eurofunk call","status":"confirmed","eventType":"default",
       "htmlLink":"https://www.google.com/calendar/event?eid=YWJj&ctz=Europe/Bucharest",
       "start":{"dateTime":"2026-12-08T12:30:00+02:00","timeZone":"Europe/Bucharest"}},
      {"id":"b","summary":"Holiday","start":{"date":"2026-12-08"}},
      {"id":"c","summary":"Gone","status":"cancelled","start":{"dateTime":"2026-12-08T13:00:00+02:00"}},
      {"id":"d","summary":"Nope","start":{"dateTime":"2026-12-08T14:00:00+02:00"},
       "attendees":[{"email":"x@y","self":true,"responseStatus":"declined"}]},
      {"id":"e","summary":"Deep work","eventType":"focusTime","start":{"dateTime":"2026-12-08T15:00:00Z"}},
      {"id":"f","summary":"  ","eventType":"FROM_GMAIL","start":{"dateTime":"2026-12-08T16:00:00.000Z"},
       "attendees":[{"email":"x@y","self":true,"responseStatus":"accepted"}]}
    ]}
    """

    func testDecodeKeepsOnlyTimedMeetingsVictorDidNotDecline() throws {
        let events = try XCTUnwrap(P.decode(Data(sample.utf8)))
        XCTAssertEqual(events.map(\.id), ["a", "f"])
        XCTAssertEqual(events[0].title, "Eurofunk call")
        XCTAssertEqual(events[0].start, P.parseDate("2026-12-08T10:30:00Z"))
        XCTAssertEqual(events[1].title, "(no title)")
        XCTAssertNotNil(events[1].start, "fractional seconds parse too")
    }

    func testDecodeRejectsGarbageButAcceptsNoEvents() {
        XCTAssertNil(P.decode(Data("Error: no valid cached token found".utf8)))
        XCTAssertEqual(P.decode(Data("{}".utf8)), [])
        let refusal = #"{"content":[{"text":"Cannot complete request because one or more events are restricted by DLP or grounding policies.","type":"text"}],"isError":true}"#
        XCTAssertNil(P.decode(Data(refusal.utf8)), "a DLP refusal is a failure, not an empty calendar")
        XCTAssertEqual(P.decode(Data(#"{"summary":"Victor","timeZone":"Europe/Bucharest"}"#.utf8)), [],
                       "a calendar with nothing in the window answers without an events key")
    }

    func testDueFromTenMinutesBeforeUntilTenMinutesAfter() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let e = P.Event(id: "a", title: "Call", start: start)
        let due = { (offset: TimeInterval) in P.due([e], now: start.addingTimeInterval(offset), dismissed: []) }
        XCTAssertTrue(due(-601).isEmpty, "11 min early: not yet")
        XCTAssertEqual(due(-600), [e])
        XCTAssertEqual(due(0), [e])
        XCTAssertEqual(due(599), [e])
        XCTAssertTrue(due(600).isEmpty, "10 min after the start it goes by itself")
        XCTAssertTrue(P.due([e], now: start, dismissed: [e.key]).isEmpty, "dismissed stays dismissed")
    }

    func testMovedEventRingsAgainAndSoonestComesFirst() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let early = P.Event(id: "x", title: "Early", start: t)
        let moved = P.Event(id: "x", title: "Early", start: t.addingTimeInterval(300))
        let late = P.Event(id: "y", title: "Late", start: t.addingTimeInterval(120))
        XCTAssertNotEqual(early.key, moved.key)
        let due = P.due([late, moved, early, early], now: t, dismissed: [early.key])
        XCTAssertEqual(due.map(\.title), ["Late", "Early"])
    }

    func testTextAndStamps() {
        let tz = TimeZone(identifier: "Europe/Bucharest")!
        let e = P.Event(id: "a", title: "Eurofunk call", start: P.parseDate("2026-12-08T10:30:00Z")!)
        XCTAssertEqual(P.text(e, timeZone: tz), "Eurofunk call · 12:30")
        XCTAssertEqual(P.text(e, alsoDue: 1, timeZone: tz), "Eurofunk call · 12:30  (+1)")
        XCTAssertEqual(P.localStamp(e.start, timeZone: tz), "2026-12-08T12:30:00")
        XCTAssertTrue(P.isDue(lastPoll: nil, now: Date()))
        XCTAssertFalse(P.isDue(lastPoll: Date(), now: Date().addingTimeInterval(60)))
        XCTAssertTrue(P.isDue(lastPoll: Date(), now: Date().addingTimeInterval(300)))
    }

    func testOpenCalendarGoesToTheEventOrElseTheCalendar() throws {
        let events = try XCTUnwrap(P.decode(Data(sample.utf8)))
        XCTAssertEqual(P.openURL(events[0]).absoluteString,
                       "https://www.google.com/calendar/event?eid=YWJj&ctz=Europe/Bucharest",
                       "Google's htmlLink opens the calendar with the event up as a dialog")
        XCTAssertNil(events[1].link)
        XCTAssertEqual(P.openURL(events[1]).absoluteString, "https://calendar.google.com/calendar/r")
        let odd = P.Event(id: "z", title: "x", start: Date(), link: "javascript:alert(1)")
        XCTAssertEqual(P.openURL(odd).absoluteString, "https://calendar.google.com/calendar/r")
        XCTAssertTrue(BottomLeftBanner.autoOnTop(click: .dismiss), "Open Calendar sits over Dismiss")
    }
}
