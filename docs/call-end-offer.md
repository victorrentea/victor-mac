# 📞 Call ended → write the recap? (`CallEndOffer` + `CallEndOfferPolicy`)

Asked for on 2026-12-10: when a **Zoom or Teams** call ends, a small pill asks whether
to start `/call-summary`.

- **Signal**: `MeetingDetector`'s falling edge (a meeting app stops capturing the mic,
  polled every 3 s). The detector now also reports **which desktop call app** it saw
  holding the mic during the meeting (`onMeetingChanged(active, app)`), remembered across
  the whole meeting, because the first captor can be Chrome while Zoom is still joining.
- **Only Zoom and Teams desktop** (`us.zoom.xos*`, `com.microsoft.teams*`). A browser
  holding the mic (Meet, Teams-web, a recording page) gets no pill: it is not reliably a
  call worth an email.
- **At least 2 min** of call (`minCall`): a mic test or a wrong join is not a call.
- **7 s settle** (`settle`): Zoom/Teams release the mic for a tick when the input device
  changes mid-call; the mic coming back within 7 s is the same call, and no pill.
- **The pill**: bottom-left, **off the projected Retina** (`NSScreen.offRetinaScreens`),
  the app's own icon, `Zoom call ended · write the recap?`. **Start** on top (click),
  **Dismiss** below, filled by a 10 s countdown (paused while hovered), then it sinks by
  itself. Click-only: the corner is on the way to the Dock. A new call starting takes it down.
- **Start** opens a new Terminal with an interactive `claude '/victor-private:call-summary'`
  in `~/workspace/assistant` (mails to clients run from there, so the learnings land in
  that memory), via `InteractiveClaude.launch` — shared with the 16:45 wrap-up offer.
- **Button order**: `BottomLeftBanner.autoOnTop` puts `Start` on top like `Send`
  (the action that launches something sits above). That also flipped the wrap-up pill
  (`SummaryReminder`: Start over Later).

Test hooks (`127.0.0.1:55123`): `GET /test/call-end` (state JSON), `/test/call-end/zoom`,
`/test/call-end/teams` (show the pill now), `/test/call-end/dismiss`.
