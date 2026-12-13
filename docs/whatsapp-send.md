# 💬→📱 WhatsApp send (`WhatsAppSender`)

`POST /whatsapp/send?phone=<digits>` on 55123, body = the text. Loopback only (not a tablet
route). Sends one message through the Mac **WhatsApp desktop app** and answers
`{"ok":…,"detail":…}`, 200 when the bubble was read back, 502 otherwise.

Why here: `wa-later` (victor-skills-private/skills/whatsapp-web) schedules WhatsApp messages
and its web session logs out; the desktop app stays signed in, but pressing its Send button
needs Accessibility, which a script run by an agent or by launchd does not have and this app
does. The first version (13 Dec 2026, morning) had Codex computer use press it: ~50k tokens
and 1-2 minutes with WhatsApp in front. This one has no LLM and takes ~2 s.

How:
0. WhatsApp not running → it is launched in the background (`openApplication`, `activates = false`)
   and the send waits up to 45 s for `ChatListView_TableView`, then 3 s more.
1. `whatsapp://send?phone=…&text=…` opened with `activates = false`: WhatsApp itself resolves
   the number and prefills the box, **without coming to the front** (measured: Chrome stayed
   frontmost). No search box, no typing.
2. Wait until `ChatBar_ComposerTextView` holds exactly that text. Nothing is pressed before.
3. `NavigationBar_HeaderViewButton` is the open chat's title. If it is a phone number (an
   unsaved contact) it must end in the number asked for; a saved contact shows a name, and
   then the link is the only proof.
4. `AXPress` on the button whose identifier starts with `ChatBar_Send` (it replaces
   `ChatBar_VoiceMessageButton` once the box has text).
5. Proof: the box changed and a `WAMessageBubbleTableViewCell` whose description starts with
   "Your message" contains the text.

A link WhatsApp cannot open (unknown number) raises a one-button `AXSheet`; it is closed and
its words come back in `detail` ("This link couldn't be opened…"). Tried with country code 999.

`GET /test/whatsapp/ax` dumps the window's AX tree (role, identifier, description, frame,
actions): read it again when a WhatsApp update renames the identifiers above (26.49 here).

The rate limit (90 s apart, 6 an hour) and the queue live in the caller, `bin/wa-desktop` and
`bin/wa-later`, not here.
