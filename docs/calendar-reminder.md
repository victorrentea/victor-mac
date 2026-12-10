# 📅 Calendar reminder

Asked for 9 Dec 2026, after a lunch call with Eurofunk where 50 people waited seven
minutes for Victor to join. **10 minutes before** any event with a start *time*
in the **primary** calendar or in **"Training Victor Rentea"**, a **blue pill** with the Google Calendar logo and
`<title> · HH:mm` comes up in the bottom-left corner of **every screen except the
built-in Retina** — the ASUS on the road, the four home screens at home. The Retina
is what the room sees; a call reminder is not their business.

- **Dismiss** (or a click anywhere on the pill, or a right-click) takes it down for
  good: the dismissal is kept in `UserDefaults` (`calendarReminder.dismissed`, last
  300), so a restart doesn't bring it back.
- **Open** (the top button, over Dismiss; asked for the same day, shortened from
  "Open Calendar" on 2026-12-10 — the logo already says calendar) opens the
  event in the default browser through Google's `htmlLink`
  (`https://www.google.com/calendar/event?eid=…`), which lands on Google Calendar with
  the event's details up as a dialog — the Zoom/Meet link is one click away there.
  Opening it counts as seeing it: the pill goes, like Dismiss. An event without a link
  (or a simulated one) opens `calendar.google.com/calendar/r`.
- Not clicked, it leaves by itself **10 minutes after the start**.
- Click-only, like the ✈️ check-in pill: a hand passing through the corner on its
  way to the Dock cannot wave it away.
- No sound. Victor: *"să nu fie prea invaziv … vedem dacă mă supăr că e prea insistent"*.
- Several due at once: the soonest shows, with `(+N)`; dismissing it shows the next.
- **Retina alone** (no external screen plugged in): the pill goes on the Retina,
  because a reminder nobody sees is worse (`NSScreen.offRetinaScreens`).

**Why two calendars.** The courses and the client calls (Eurofunk, MM, the
coaching) are organised by "Training Victor Rentea", and many of them never land
in the primary one — the 8 Dec call that started this was only there. Holidays,
birthdays and "Emma" are left out. `UserDefaults` `calendarReminder.calendars`
(an array of calendar ids, `primary` for the main one) overrides the list.

Every timed event counts — the 9:30 training itself, lunch calls, evening calls.
Skipped: all-day events, cancelled ones, ones Victor **declined**, and out-of-office /
focus-time / working-location blocks. An event moved to another hour rings again at
the new hour (the key is `id@start`).

## How it reads the calendar

`gwscli calendar list_events --startTime <now−11 min> --endTime <now+2 h>
--orderBy startTime`, Google's official Workspace CLI (`~/.local/bin/gwscli`), the
same one `reminder-cli` uses: plain HTTPS, no browser, no model, ~1 s. Not the
Calendar MCP connector (it lives inside a Claude session — a `claude -p` every five
minutes would spend quota on a fixed query) and not EventKit (the Google account is
not in macOS Calendar, and it would add a TCC grant).

- **One call per calendar**, and each keeps its last good answer. Google refuses a
  *whole window* when one event in it trips its DLP policy (`{"isError":true,
  "content":[{"text":"…restricted by DLP or grounding policies."}]}`, exit 1) —
  seen on 9 Dec 2026 for the primary calendar on 8 and 15 Dec, apparently over a
  Deutsche Bank invite whose description carries a "confidential" disclaimer.
  The Training calendar answered for the same days. Such a refusal is a failure,
  never an empty calendar.
- Polled every **5 min** (first poll 20 s after launch); a **15 s tick** decides
  what shows from the last answer, so the pill is on time even when a poll fails.
- A failed poll is logged **once per kind of failure**, not every 5 min.
- **The calendar scope is granted once, by hand**: `gwscli auth login calendar
  list_events` (incremental OAuth; the Gmail/Tasks scopes stay). Until then the log
  says `no valid cached token found` and nothing shows.

## Testing

- `GET /test/calendar` — last poll and its result, the events it knows, which are
  due, what the pill shows.
- `GET /test/calendar/poll` — ask Google now (then `/test/calendar` for the result).
- `GET /test/calendar/simulate` — a fake "Test call with Eurofunk" starting in 5 min:
  the real pill, on the real (off-Retina) screens.
- `GET /test/calendar/simulate/ending` — one that started 9 min 45 s ago: proves the
  pill takes itself down (within the 15 s tick after the 10 min mark).
- `GET /test/calendar/dismiss` — what the Dismiss button does.
- `GET /test/calendar/open` — what the Open button does (opens the browser).
- `GET /test/calendar/clear` — drop the simulated events.
- Unit tests: `CalendarReminderPolicyTests` (which events, a DLP refusal is not "no events", the ±10 min window,
  dismissed stays dismissed, a moved event rings again, the pill text, where Open goes).
