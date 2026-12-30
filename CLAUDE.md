# Victor macOS Addons

macOS utilities for live training workshops, running on the trainer's Mac.
Menu bar app, **💬 icon**.

**Renamed on 2026-11-20**: folder and repo `victor-macos-addons` → `victor-mac` (GitHub
redirects the old URL), and the app **Victor Addons → `/Applications/Victor Mac.app`**
(process name `Victor Mac`). Deliberately **unchanged**: bundle id and LaunchAgent label
`ro.victorrentea.macos-addons` (TCC grants hang on the bundle id + signature), the signing
identity `Victor Addons Local Code Signing` (shared with Walkie Talkie and the other apps),
the Swift target `VictorAddons` and `~/.victor-addons/`.

**Since 2026-09 this is one of two apps.** Every desktop effect, the soundboard
and the 🔥 whip were extracted into [`victor-effects`](https://github.com/victorrentea/victor-effects)
(**🎆**, a separate public repo beside this one). This app keeps the training
session — transcription, hotkeys, the break timer, the tablet transport, the
join link — and *proxies* the effect and sound routes to it.

**This file is a router, not documentation.** The full docs — every decision, what
was tried and failed, the numbers that were measured — live in `docs/*.md`, split by
feature zone. **Read the zone's doc BEFORE touching its code**; the details there are
load-bearing, not commentary.

## Architecture

- **Two apps, one HTTP contract.** This app listens on **55123** as it always
  has; `victor-effects` listens on **55124**. `EffectsProxy` forwards every
  `/effect/*`, `/sound/*`, `/sounds/*`, `/alarm/*`, `/bt-compensation*`,
  `/tiles*`, `/state` and the historic `/test/<effect>` aliases verbatim, merges
  the two halves of `/ping`, and answers `effectsUp:false` when the other app is
  down. **The port did not move** because seven local clients point at 55123 —
  the IntelliJ plugin's baked default, the VS Code extension, `hands-off.sh`, the
  Chrome extension, the prompt-capture hook, the test scripts — plus
  `adb reverse tcp:55123` and the relay. Three effect names stay **local**:
  `training-end`, `stop-all` (local *then* forwarded) and `focus-playlist`.
  The authoritative table is `EffectsProxyRoutingTests`.
- **One gesture goes the other way**: the effects app fires
  `GET /effects/event?type=coffee-popped&x=&y=` back here (`onEffectsEvent`),
  because the ☕ pixels left but the break watch did not.
- **`AddonSounds`** keeps the sounds that must ring even with the effects
  app stopped: the break gong and 🏁 "over and out". Everything else is played
  over there.
- **😴 Claude insomnia is a third app since 2026-10-08**:
  [`victor-insomnia`](https://github.com/victorrentea/victor-insomnia) (public,
  beside this checkout) — its own ☕ / 🛏 in the menu bar, test hooks on
  **55125**. This app answers it one question, `GET /chrome/audible` (it owns
  the Chrome extension's socket). 🛰️ Claude RC (the `claude remote-control`
  watchdog) **moved there too** on 2026-10-16, next to the `/rc` count it feeds.
- **📶 Victor Net is a fourth app since 2026-10-20**:
  [`victor-net`](https://github.com/victorrentea/victor-net) (public, beside this checkout) —
  the network icon in the menu bar, 🔌 Wired, 📈 Traffic, 🛜 Auto Mobile Hotspot, the 📶
  roaming meter and pill, ⏸ Pause Claude on roaming data, and every Bluetooth exchange with
  the phone app. Nothing here talks to it.
- **🪞 Victor Mirror is a fifth app since 2026-10-26**:
  [`victor-mirror`](https://github.com/victorrentea/victor-mirror) (private, beside this
  checkout, port **55127**) — 🪞 Virtual Desktop (the invisible screen with Victor cut out
  over the Retina), so that redeploying this app no longer kills the screen and the
  Teams/Zoom share on it. Left here: the vendor check that keeps every overlay off that
  screen (`PhysicalScreens.swift`), `/mirror/exclusions` (its silhouette's window ids, for
  🔎 `ShareZoom`) and a forward of `/test/virtual-desktop` (`MirrorProxy`). 🔊 Auto Share
  Faceover and 🎞️ Retina 60 Hz in Zoom/Teams spent a few hours of that day there and
  are **back here** (`ZoomSharePrep`, `RetinaRefreshCap`).
- **🪄 Victor Mic is a sixth app since 2026-11-20**:
  [`victor-mic`](https://github.com/victorrentea/victor-mic) (private, beside this checkout,
  port **55128**, no icon) — the noise-cancelled "Victor Mic" input (a BlackHole-derived HAL
  driver + DeepFilterNet3 on the system default input, only while an app reads it). Here: only
  the 🪄 row of the 🎙️ menu (`VictorMicLink`); its source is whatever `SystemMicKeeper` keeps
  as the default input.
- **Neither app waits for the other.** No launch ordering, no shared process;
  each degrades on its own.
- **Single Swift process**: `VictorAddons` is the main application combining menu bar UI and overlay functionality
- **LaunchAgent**: `ro.victorrentea.macos-addons.plist` — starts on login, no KeepAlive. The effects app has its own, `ro.victorrentea.victor-effects.plist`, with no ordering between them
- **Components**: All features run in same process with direct method calls (no IPC needed)
- **Sources**: `Sources/VictorAddons/*.swift` (~94 files); Python sidecars in `whisper-transcribe/`, plus `powerpoint-monitor` / `intellij-monitor`
- **One shared package**: `.package(path: "../victor-mac-kit")` — the ⌃P-hold **crop** (`CropSelectionOverlay`, `CropGeometry`, `CropCapture`, and since 2026-10-04 `RegionDrag` — the drag's ⌘ move / ⌃ square, also driving the 🔦 `GlassSpotlight`, which uses only ⌘) lives there since 2026-09-10 because Walkie Talkie drags out the same region with the mouse wheel, and one gesture deserves one implementation. It is a **path** dependency: a fresh clone needs `victor-mac-kit` checked out beside this folder, which is the trade for editing the shared code and rebuilding in one step. Both apps are only ever built on this Mac

**Tech**: Swift, AppKit, AVFoundation, Swift Package Manager; Python 3.12 sidecars; `claude -p` on the subscription (sonnet, for the 🎙️ distillation)
**Build**: `swift build && swift test`
**Secrets**: `AGENTMAIL_API_KEY` in `~/.training-assistants-secrets.env` (📬 Flux inbox). The two Anthropic keys in that file — `ANTHROPIC_API_KEY` and `WISPR_CLEANUP_ANTHROPIC_API_KEY` — are **out of credit and nothing in this app uses them any more**; they are also why every `claude` launcher here starts with `env -u ANTHROPIC_API_KEY` (an exported dead key shadows the subscription and fails auth).

## Documentation map

| doc | covers |
|---|---|
| [docs/transcription.md](docs/transcription.md) | 💬 **Captions of the participants** (Zoom/Teams output via `CallAudioTap` → Apple on-device `SpeechTranscriber` → `CallCaptionsPill`, bottom of the Retina left of the camera, over every overlay: faint and out of the share, solid on hover, big and shared on click, a new line at each pause; 📡 tick), 🎬 **Live subtitles** (ElevenLabs Scribe v2 Realtime + batch corrections, menu switch, off by default — the *only* thing here that leaves this Mac; **Walkie Talkie's `LiveCaptionBand` since 2026-10-14**, on the screen the pointer is on when switched on), 💬 Whisper live transcription (AC-power-driven, local, unchanged), heartbeat + output watchdog, 🎙️ "Ce tocmai am spus" picker (**a menu row since 2026-09-17, no shortcut** — it gave ⌘⌃V to the clipboard→notes append; `TranscriptDistiller`), the `whisper-transcribe` Python engine (PortAudio discipline, supervised threads, quiet crashes) |
| [docs/keyboard-overlays.md](docs/keyboard-overlays.md) | ⌨️ hold-to-see cheat-sheets (`KeymapOverlay`): ⌥ / ⌥⇧ / ⌃⌥ emoji sheets (`EmojiKeyLayer`) + ⌘⌃ shortcut sheet, pictograms, accents, sync tests; 😀 **left ⌥ ×2 emoji picker** (`EmojiPickerController` + `EmojiBoard`: emoji not on a key, a board where each used emoji lands once and never moves, en/ro search strip) |
| [docs/hotkeys-launchers.md](docs/hotkeys-launchers.md) | 🤖 terminals ⌘⌃C/Q/T + quarter placement + tiling, 📝 ⌘⌃N notes doc, 📝 ⌘⌃B the folder-less VS Code window → front on the Retina (`VSCodeScratchWindow`), 💬 ⌘⌃W WhatsApp → front on the mouse's screen (`WhatsAppFront`), 📕⌘⌃K / 📧⌘⌃G / 📅⌘⌃L openers, 📤 ⌘⌃M Reminder mail (`ReminderMail`; the ✉️ TO DO draft/`GmailCompose` was deleted 2026-09-14), 🤖 ⌘⌃P selection → agent prompt + its clipboard-only menu row, 📋 ⌘⌃Z/E/R snippet paste, 🎧 ⌘⌃F focus playlist toggle (`FocusPlaylist`), 🔍 ⌘⌃U magnifier-style flip (`ZoomLensWatch` — decides whether a Zoom share carries the magnification at all), ⬇️ ⌘⌃D Downloads in Finder, ⌘⌃⌥D dark mode, Wheel×2 given up to Walkie Talkie, 🔎 Cmd+scroll terminal font zoom (`TerminalZoomSizeLock`), 🔄 mouse-wheel scroll reversal (`ScrollReversal`, replaces Scroll Reverser, checkbox under Extra, default ON), ⬇️ back thumb button → Return (`BackButtonEnter`, replaces LinearMouse), 🩹 dead 1-Q-A-Z keys: right ⌘⌥ stand-ins + **F2 mini keyboard by the mouse** (`BrokenKeysPad`), ⇥ **⌥Tab in Chrome → ⌘Tab-style strip of the 5 most recent tabs** (`ChromeTabSwitcher` + `victor-chrome/victor-addons/tab-switcher.js`) |
| [docs/victor-search.md](docs/victor-search.md) | 🔍 **Victor Search, ⌘Space (taken from Spotlight; `VictorSearch.commandSpace` gives it back) and ⌘⌃3** (`VictorSearchPanel`): one Spotlight-looking box for **apps** (directory scan, prefix/initials/typo matching, launch-habit ranking), his **notes** in the VS Code notes window, grouped like that window's own 🔎 box (`NotesSearch`: live through `victor-vsc`'s `/note-search` + `/note-reveal` found in `~/.walkie-talkie/ide/`; **with VS Code closed, from disk** through `~/.walkie-talkie/notes-manifest.json` + the hot-exit backups, `NoteSearchCore` being a tested port of the extension's rules; picking then launches VS Code and reveals the line), **modes** — the default list is apps + slides only; ⌘1 Gmail (badge, no source yet) / ⌘2 VS Code notes (badge) / ⌘3 Slides while the panel is key, and the **slides** of every deck (thumbnail grid in three tiers, opens the deck at that slide in PowerPoint — `SlideNavigator`); the slide engine on 55131 as this app's child (`SlideEngine`: spawned on open, dies with the app, idle exit); Spotlight's measured metrics and what could not be matched; the `/victor-search` hook the PowerPoint font bar's 🔍 calls |
| [docs/clipboard-history.md](docs/clipboard-history.md) | 📋 ⌘⇧V clipboard history — Flycut's gesture **with images** (`ClipboardHistoryOverlay` + `ClipboardHistoryStore` + `ClipboardHistoryPolicy`): the bezel, a quarter-of-the-screen image, "12 minutes ago" instead of the source app, pixels on disk in Caches and never in memory, the three self-cleaning ceilings, why Flycut has to be quit |
| [docs/session-notes.md](docs/session-notes.md) | 🥞 bottom-left pills stack at most two (`BottomLeftStack`), 📝 ⌘⌃S selection-or-clipboard → notes (`SessionNotesAppender`), 📝 ⌘⌃V clipboard→notes (took the key from the 🎙️ picker on 2026-09-17, was ⌃⌥V), bottom-left notes pills: markers, rising/sinking exits, `HoverMotionGate` |
| [docs/audio-sounds.md](docs/audio-sounds.md) | ⏺️ **Record voice** (`VoiceRecorder`: the mic transcription hears — DJI over the laptop mic — into `~/Downloads/*.m4a`, big red dot + clock status item to stop), 🎙️ **voice meter while screen-sharing** (`MeetingShareWatch`: Zoom `CptHost`/share windows or Teams' sharing control bar, debounced; `VoiceMeter`: K-weighted momentary loudness on the mic the meeting captures — Krisp first — speech gate, normal/top/peak/voiceRef, `/voice/level`, `voiceSharing` in `/ping`, pushed to victor-effects' ceiling), 🔊 **the pre-Tahoe volume HUD at the bottom centre** (`VolumeHUD`: volume keys swallowed at the HID tap, volume set here, so the corner pill never shows), Mute 🎶 during Wispr dictation (`CoreAudioManager`), pauza muzicii din Chrome pe durata dictării (`ChromeBridge` :8766 + `victor-chrome/victor-addons/`, fronturi din listener-ul pe lista de procese audio), tablet→Mac sound routing + `SoundsManifest` anti-drift, **Bluetooth speakers**: BT wake-up compensation (**moved to `victor-effects`**, together with `SoundsManifest` and `BluetoothKeepAlive`), `AddonSounds` (the two sounds this app still plays itself), `OutputRouter` (one owner of the default output: the `USB2.0 Device > Bose > JBL` ladder that takes over on connect and hands back when the headset comes off, plus the blocklist that keeps the DJI lavalier — a microphone macOS publishes as an output — off **both** default outputs; no-polling CoreAudio listeners) |
| [docs/screenshots.md](docs/screenshots.md) | 📸 ⌃P screenshot: tap = full screen, hold = crosshair crop (shared with Walkie Talkie via `victor-mac-kit`; **a crop draws no border since 2026-09-10**); flash geometry, retention policy, cursor marker in filename |
| [docs/training-end.md](docs/training-end.md) | 🏁 End-of-training sequence (`TrainingEndSequence`): the tablet's 🏁 chip, 10 s of room silence → a 10 s finish-line countdown on the shared yellow bar with a flag riding its head → "over and out"; the `VICTOR_VOICE` pulse whisper emits so "quiet" means one thing app-wide |
| [docs/break-timer.md](docs/break-timer.md) | 🕰️ **participants' clock under the menu bar clock** (`ParticipantClock`: today's ☕️ country, only when its time differs), ☕️ Break countdown overlay (seven-segment watch, country picker, fullscreen break screen), ☕ coffee hold-charge → start/shorten break, 📸 Group Photo prompt, 🧠 **brain battery** (`BrainBatteryIndicator`: its own status item, full at a break's end, empty 75 min later, blinks red; Extras tick, default on) |
| [docs/summaries.md](docs/summaries.md) | ☕️→📝 break-summary delta (`BreakSummaryLauncher` + `summarize-on-break.sh`), 📝 wrap-up offer at 16:45/17:15 (`SummaryReminder`) |
| [docs/recent-speech.md](docs/recent-speech.md) | 🎙️ `GET /transcript/tail?seconds=30|60` (`RecentSpeech`, loopback only): the last 30/60 s of today's transcript as JSON, pulled by Walkie Talkie's ⚡ question modal to make it the research topic. Replaced the 🔬 Fact-check last 30 s / 1 min menu rows on 2026-11-25 |
| [docs/flux-email-agent.md](docs/flux-email-agent.md) | 📬 AgentMail inbox poller (`FluxInboxPoller` + `FluxMailPolicy`), 🔔 its WebSocket doorbell (`FluxInboxDoorbell`), 📬 menu item, 📬→🤖 email agent (`FluxAgentLauncher` + `flux-agent.sh`) — **read the security posture before changing anything** |
| [docs/home-awake.md](docs/home-awake.md) | 🏠 Home Wi-Fi keeps the screen on (`HomeAwake` + `HomeAwakePolicy` + `DisplaySleepAssertion`): while associated with a configured home SSID the display never idles, so the screen saver → lock path never starts (⌃⌘Q and the lid still lock); CoreWLAN `.ssidDidChange` + a 60 s backstop poll, the SSID in `UserDefaults` not in a branch, why not `caffeinate` and why not `victor-insomnia`'s kernel flag |
| [docs/checkin-alarm.md](docs/checkin-alarm.md) | ✈️ airline "check-in is open" mails → hourly `gmail-cli` search (`CheckInMailWatch` + `CheckInMailPolicy`: one sender+subject clause per airline, Tarom sends none), marked read, orange click-only pill that survives restarts (`CheckInAlarm`); click opens the mail in Chrome |
| [docs/calendar-reminder.md](docs/calendar-reminder.md) | 📅 **10 min before a timed Google Calendar event → blue pill with the Google Calendar logo and the title, on every screen but the Retina** (`CalendarReminder` + `CalendarReminderPolicy`): `gwscli calendar list_events` every 5 min on the primary + "Training Victor Rentea" calendars (one call each: Google refuses a whole window over one DLP-flagged event), Dismiss or gone 10 min after the start, declined/all-day/focus skipped; the calendar scope needs a one-time `gwscli auth login calendar list_events` |
| [docs/call-end-offer.md](docs/call-end-offer.md) | 📞 **a Zoom/Teams call ended (≥ 2 min) → pill off the Retina: Start `/call-summary` over Dismiss, gone by itself after 10 s** (`CallEndOffer` + `CallEndOfferPolicy`, on `MeetingDetector`'s falling edge, which now names the call app; 7 s settle for mic blips; `InteractiveClaude` launcher shared with the wrap-up offer) |
| [docs/petclinic-branch.md](docs/petclinic-branch.md) | 🌿 **petclinic still on `main`** during a training session → purple bottom-left pill until another branch is checked out (`PetclinicBranchWarning` re-reads `.git/HEAD` every 5 s); click = dismiss for the day |
| [docs/tablet.md](docs/tablet.md) | Tablet ↔ Mac transport (USB/LAN/mDNS/Railway relay), who may call 55123 from off this Mac (`HttpAccessPolicy`), 🎬 video playback (IINA orchestration), 🔌📶→🤖 LaunchBreak auto-deploy on USB *or WiFi* (`AndroidAppDeployer`, `WirelessTabletLink`), 🔌→📱 phone app auto-deploy on USB (`PhoneAppDeployer`), 📱 phone low-battery mirror (`PhoneBatteryMonitor`) |
| [docs/displays-projector.md](docs/displays-projector.md) | 📡 **the screen-share menu bar item** (`ScreenShareMenu`, 2026-11-19: every row below lives there, not in 💬; on the bar only while an external screen is plugged in, Zoom/Teams runs or a share is live), 🖥️ auto display arrangement (`DisplayArrangementManager`, `KnownDisplays`), 🖥️ **◀ ASUS left / ASUS ▶ right** row, only the applicable one (`AsusSide`: move the ASUS to either side of the Retina, remembered for every auto-arrangement), 🎥 **Layout Zoom** menu row (only while Zoom or Teams runs) (`ZoomMeetingLayout`: meeting left, Participants over Chat right, on the monitor above the Retina) — also **Teams** since 2026-10-16 (`TeamsMeetingLayout`: window fills that monitor, chat docked right, Gallery 9 people, all by Chromium DOM id), 🔴 presentation detection + aggressive 😶😶😶 silent-transcription warning, ▶️ Zoom join-preview auto-press (`ZoomJoinAutoStart`), 🖥️ **PowerPoint Presenter View → leftmost external, slides → Retina** (`PowerPointPresenterPlacement`, AX, not AppleScript), 🔍 **which magnifier style the remote can see** (`ZoomLensMode` + `ZoomLensWatch`: full-screen zoom is applied at scanout and never reaches a screen share, the PiP lens does — plus the three dead ends, measured), 🔎 **our own full-screen zoom in a window** that every share carries (`ShareZoom`: live ScreenCaptureKit minus its own window, pointer = fixed point so clicks stay true) — **⌥+scroll drives either it or the macOS magnifier, ⌥ + wheel click flips which** (`ZoomEngine`), ⚠️ **⌥+scroll during a share → "⌥ + wheel click for Zoom"** by the cursor (`ShareZoomHint`, seen at the HID tap), 🔦 **⇧ + wheel-drag → frosted glass everywhere but one box**, Esc clears (`GlassSpotlight`: the crop's ⌘ move via `RegionDrag`, one level under `ShareZoom` so both zooms magnify it; dashed outline while dragging, fading glass; **scroll on the glass zooms the box** to the middle, ≤ 80% — `GlassSpotlightZoom` + `GlassSpotlightLens`); 🎞️ **Retina 60 Hz while Zoom/Teams runs** (`RetinaRefreshCap`, ticked by default), ⛶ **Auto Share Faceover** (`ZoomSharePrep`, back from Victor Mirror the day it left) |
| [docs/overlay-effects.md](docs/overlay-effects.md) | **the effects themselves moved to `victor-effects`** — what is left here is `JoinLinkBanner` + the WebSocket overlay, 🟢 Interact Link, and the addons↔effects contract (what is proxied, what stayed, what crosses the webhook) |
| [docs/feedback-form.md](docs/feedback-form.md) | 📝 formularul de feedback pe FreeOnlineSurveys: intrarea de meniu sub 🟢 Interact Link, comanda pe `ChromeBridge`, automatizarea din extensia Chrome, `/feedback-form/publish` + `/link/publish` + `/link/hide` + `/session/name` |
| [docs/hands-off.md](docs/hands-off.md) | ✋🔒 the warning an agent raises while it drives the GUI: amber frame + four slowly pulsing 🔒 in the screen corners, **hover a 🔒 to read what the agent is doing** (no bottom pill since 2026-09-28) (`/hands-off/*` HTTP API, `./hands-off.sh` → `~/bin/hands-off`) + `SyntheticInputWatch`, tap-ul care le ridică singur pentru orice input sintetic; ✋ **takeover**: **două** click-uri pe 🔒 în 1,5 s (primul doar armează; sau ⌃⌘⎋ de două ori) oprește comanda din `hands-off run` (exit 75 + `✋ HANDS-OFF INTERRUPTED…`, 60 s de refuz, marker `~/.victor-addons/hands-off.takeover`) |
| [docs/memory-pressure.md](docs/memory-pressure.md) | 🟥 red plate under the menu bar icon when paging costs CPU (`MemoryPressurePolicy` + `MemoryPressureMonitor`): why the **compressor**, not `vm.swapusage` and not swapins — the 2026-09-17 thrash measurement that settled it; hysteresis + 3-sample sustain; why the warning stays in the menu bar and off the projected retina |
| [docs/activity-monitors.md](docs/activity-monitors.md) | powerpoint-monitor, intellij-monitor (Python sidecars feeding the daemon), 📑 slides seen, 💾 PowerPoint auto-save (`PowerPointAutoSave`: a real save after 3 min unsaved and 3 s of idle hands; each scripted save noted for the training-assistant daemon), 💾 last save in PowerPoint's status bar (`PowerPointSavedBadge`) |
| [docs/menu-bar.md](docs/menu-bar.md) | menu philosophy (the menu is not a second cheat-sheet — removed rows), 🎓 **Start / Resume session + the AI survey** (`TrainingSessionControl`: the training-assistant host page's gestures as rows), ☠️ Kill port, the banner chip layout, ⏱️ Resumed row colouring, 🔄 Reverse Mouse Wheel (the one default-on checkbox). 🖥️ **tart VM running** — a separate status item that appears only while a `tart run` VM is up, with ⏹ Stop (`TartVMIndicator`). ⏰ **Background jobs** — every `ro.victorrentea.*` LaunchAgent with its health in a 💬 submenu, ⏰❌ on the bar only while one fails, dated one-shots retired after they ran (`BackgroundJobs`). The ⭐️ Effects submenu and the 🔥 Whip Agent row live in `victor-effects` now |
| [docs/testing.md](docs/testing.md) | all headless `GET /test/*` hooks on `127.0.0.1:55123` (`TabletHttpServer`) + `./test-transcription-control.sh` — check here before testing anything by clicking. The effect hooks still answer on 55123, **through the proxy**; their documentation is in `victor-effects/docs/testing.md` |
| [docs/conversations-backup.md](docs/conversations-backup.md) | 🗄️ daily merge of every local AI conversation (Claude Code/desktop, Copilot CLI/JetBrains/VS Code, Codex) onto the "Vic" drive when it is plugged in — `conversations-backup.sh` + its own LaunchAgent, no Swift; never deletes, keeps shrunk files aside |
| [docs/sidebar-icons.md](docs/sidebar-icons.md) | 🗂️ Finder sidebar symbols on the Drive folders that wipe them: `SidebarIconsRestamp` watches My Drive / Conta / Acte / ###sesiuni and re-inserts the coded rows (took over the `ro.victorrentea.sidebar-icons.restamp` LaunchAgent on 2026-10-25); the helper app, artwork and `sidebar-icon` CLI stay in `~/Library/Application Support/VictorSidebarIcons` |
| [docs/walkie-dict-sync.md](docs/walkie-dict-sync.md) | 📖 Walkie Talkie's `vocabulary.txt` ⇄ Wispr Flow's Dictionary every 10 min (`WalkieDictSync` runs `walkie-talkie/helpers/walkie-dict sync`) |
| [docs/whatsapp-send.md](docs/whatsapp-send.md) | 💬→📱 `POST /whatsapp/send?phone=` (`WhatsAppSender`): one WhatsApp message through the **desktop app**, deep link in the background + Send pressed through Accessibility, bubble read back; no LLM, starts WhatsApp if needed. The sender behind `wa-later`'s scheduled messages. ⏰ **Send later button over WhatsApp's Send button** (`WhatsAppLaterButton`: shown while WhatsApp is frontmost with a draft; menu of times → number read from the contact card → `wa-later` → box emptied with ⌘A+Delete). Dead ends (AX-written text is not "typed", the microphone fallback); `GET /test/whatsapp/ax` dumps the window's AX tree |
| [docs/deployment.md](docs/deployment.md) | `build-app.sh`, LaunchAgent install (**two** of them since the split), stable code-signing identity, Accessibility grants, single-instance lock, reopen-replaces-it (`AppRelaunch`), `TerminalTiler` AX note |

## Rules that apply everywhere

- After any code change in this project, always: push to main (`git push`), run `./build-app.sh`, then restart the app (`pkill -f "Victor Mac"; open "/Applications/Victor Mac.app"`).
- **A change to an effect, a sound or the whip belongs in `victor-effects`**, and its deploy line is the other app's: `pkill -f "Victor Effects"; open "/Applications/Victor Effects.app"`. `pkill -f "Victor Mac"` no longer touches the effects — which is the point of the split, and also the first thing to check when a restart "fixed nothing".
- After any significant design, architecture, or deployment change, proactively offer to save the decision to memory for future conversations.
- **Testing during a live workshop is fine — don't hold back.** Victor doesn't mind app restarts or transcription gaps mid-session. The only constraint: the **built-in retina display is what's projected to the room**, so do any *visual* testing (overlays, screenshots) on the **right-hand external screen** instead — never put test UI on the projected retina display. (Note: the ☕️ Break overlay's `defaultFrame()` always opens on the retina by design; drag it to the right monitor, or screenshot the right screen, when verifying during a session.)
- When documenting a change, edit the matching `docs/*.md` zone file — this index only routes.

## Related

- **`victor-net`** (public, beside this checkout): the network icon and everything about the phone's hotspot and roaming (moved out 2026-10-20); test hooks on 55126.

- **`victor-effects`** (public, beside this checkout): the 🎆 app — every desktop effect, the soundboard, the 🔥 whip, the right-⌘ thumbnail panel, on port 55124. Its `docs/` is where an effect's reasoning lives now.
- Backend repo: `training-assistant` (FastAPI, provides WebSocket server)
- The `start.sh` in training-assistant also builds and launches the desktop-overlay during workshop sessions
- Transcription output is consumed by training-assistant daemon for summaries and quizzes

## Memoria lui Claude

Memoria generală (cine e Victor, cum vrea să lucrezi) e în repo-ul privat `victorrentea/assistant`.
Într-o sesiune din cloud, atașează-l la sesiune și urmează-i `CLAUDE.md`-ul. Pe Mac se încarcă singură.
