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

## ⏰ "Send later" button over WhatsApp (`WhatsAppLaterButton`)

A 22 pt disc with ⏰, drawn by this app **inside the message box, just left of WhatsApp's 😊**
(`ChatBar_EmojiButton`, which starts where `ChatBar_ComposerTextView` ends; the disc is centred
on the text's bottom line), only while WhatsApp is frontmost and its message box holds a draft.
WhatsApp is native: nothing can be added inside its window, so this is a non-activating
`.floating` panel that follows the box through AX (one full look every 2 s, the box's value and
frame every 0.4 s in between; the timer runs only while WhatsApp is in front). Until
15 Dec 2026 it was a 34 pt disc above the Send button, where it hid the newest bubble's
time and ✓✓ "seen" ticks; inside the box it covers at most the last letters of a long line.

Click → a menu: in 15 minutes, in 1 hour, today at 8:00 / 12:00 / 18:30 / 21:00 (those still
ahead), tomorrow at 8:00 / 9:00, Other time… (a field taking `wa-later --at` syntax). Then:

1. The recipient becomes a **number**. A chat that is not a saved contact is titled by it.
   For a name, the header is pressed, the number is read from the contact info sheet
   (`contact-info-view-name-number-view`: "+40 725 177 787" under the name; for yourself the
   heading is "+40 720 019 564 (You)") and the sheet is closed again. A group has no number
   and is refused.
2. `~/.local/bin/wa-later <digits> <text> --at <when>` queues it; the chat's name is left in
   the job folder (`name`) for `wa-later list`.
3. The box is emptied with **⌘A + Delete**, real keys, which is why this runs only with
   WhatsApp frontmost and the caret in the box. The ⏰ shows ✓ for a moment, with a Tink.

Dead ends, measured on WhatsApp 26.49 (13 Dec 2026), so they are not tried again:

- **Writing the box through AX** (`kAXValueAttribute`, or `kAXSelectedTextAttribute` as an
  insertion) shows the text but WhatsApp does not count it as typed: the microphone stays
  where Send should be. Set to "" the same way, the box looks empty and Send still sends
  the old text. So a chat cannot be filled by title in the background — only the link fills
  it for real — and the box is cleared with keys.
- **"The button right of the box"** as a fallback for Send pressed the microphone and
  recorded a voice message for two minutes (thrown away, never sent). `sendButton` now takes
  `ChatBar_Send…` by identifier or nothing.
- The "Starting chat" sheet WhatsApp shows while it resolves a number has one button,
  **Cancel**: only an alert whose single button is OK is dismissed.

Test hooks: `GET /test/whatsapp/later` (what the button sees, and its slot),
`…/later?at=17:30` (queue the open chat's draft as the menu would; the clear needs WhatsApp
frontmost), `/test/whatsapp/press?id=…|desc=…` (press one element, never one named Send),
`/test/whatsapp/cancel-voice`.
