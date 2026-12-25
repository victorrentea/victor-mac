import AppKit
import Foundation
import UserNotifications

class MenuBarManager: NSObject, NSMenuDelegate {
    static let BUILD_TIME = "Dec 25, 18:24"

    struct TranscriptionDebugState {
        let isTranscribing: Bool
        let isStale: Bool
        let isPausedByBattery: Bool
        let source: String
        let menuTitle: String
        let iconMode: String
        /// `auto` or a `MicRoster` id — what the tick is on.
        let chosenMic: String
        /// The mic submenu as AppKit actually holds it. It exists because
        /// *unavailable devices are greyed* is a claim about a menu, and a menu
        /// is the one surface in this app that cannot be photographed from a
        /// shell — `NSMenu` draws in the window server, on a click, over
        /// whatever is in front. The flag AppKit is holding is the whole of the
        /// fact. Same hook, same shape, as the relay's `/test/state`.
        let micRows: [[String: Any]]
        /// 🔋 `BacklogStatus` row, empty when absent.
        let backlogRow: String
    }

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    /// The ☕️ Break parent row, kept so `openBreakMenu` can unfold its submenu.
    private var breakItem: NSMenuItem!
    /// The ☕️ Break submenu — **one instance**, shown under 💬 › ☕️ Break and lent to the
    /// 🧠 battery's menu (`lendBreakSubmenu`); `breakSubmenuHolder` is the row holding it now.
    private var breakSubmenu: NSMenu!
    private weak var breakSubmenuHolder: NSMenuItem?
    /// Set by `openBreakMenu`, consumed by the next `menuWillOpen`.
    private var unfoldOnOpen: NSMenuItem?
    private var isMenuOpen = false
    /// When the ☕️ Break submenu last unfolded — `/test/state` reports it, so
    /// `openBreakMenu` can be checked without looking at the screen.
    private(set) var breakSubmenuOpenedAt: Date?

    private(set) var darkModeItem: NSMenuItem!
    private(set) var emojiOverlayItem: NSMenuItem!
    private(set) var scrollReversalItem: NSMenuItem!
    private(set) var brainBatteryItem: NSMenuItem!
    /// 🧠 Show Brain Battery was ticked/unticked; the new state.
    var onToggleBrainBattery: ((Bool) -> Void)?
    /// One row per mode, kept so the tick can move without rebuilding the menu.
    /// "Sleep under 20%" — the battery floor's own checkbox, under the modes.
    private(set) var homeAwakeItem: NSMenuItem!
    /// ⏰ Every `ro.victorrentea.*` LaunchAgent and its health; started by AppDelegate.
    let backgroundJobs = BackgroundJobs()
    // 🔌 Wired, 📈 Traffic, 🛜 Auto Mobile Hotspot and ⏸ Pause Claude on roaming
    // data moved to Victor Net (`victor-net`, its own menu bar icon) on 2026-10-20.
    private(set) var commandOverlayItem: NSMenuItem!
    private(set) var transcribeItem: NSMenuItem!
    private(set) var wsStatusItem: NSMenuItem!
    private var memoryPressureItem: NSMenuItem!
    private var clipboardLinkItem: NSMenuItem!
    private var feedbackFormItem: NSMenuItem!
    /// 🎓 What the host page was opened for (`TrainingSessionControl`).
    let training = TrainingSessionControl.shared
    private let sessionSubmenu = NSMenu()
    /// One row for good: rebuilding the submenu must not lose what was typed.
    private lazy var newSessionRow: NewSessionRow = {
        let row = NewSessionRow()
        row.onStart = { [weak self] in self?.startNewSession($0) }
        return row
    }()
    private lazy var newSessionItem: NSMenuItem = {
        let item = NSMenuItem(title: "Start new workshop", action: nil, keyEquivalent: "")
        item.view = newSessionRow
        return item
    }()
    private var surveyItem: NSMenuItem!
    private var stopSessionItem: NSMenuItem!
    private var surveyStartItem: NSMenuItem!
    private var surveyResultsItem: NSMenuItem!
    private var surveyStopItem: NSMenuItem!
    private var killSubmenu: NSMenu!
    private var portHistory: [Int] = []
    private var portItems: [Int: NSMenuItem] = [:]

    private var portRefreshTimer: Timer?
    private var stopBlinkTimer: Timer?
    private var stopBlinkAlt: Bool = false
    /// The stopped mic's slow red blink (`MicOverlay.pause`).
    private var pauseBlinkTimer: Timer?
    private var pauseBlinkLit = true
    /// The stale mic's slow grey ⇄ ink blink (`MicOverlay.idle`).
    private var idleBlinkTimer: Timer?
    private var idleBlinkLit = true
    /// 🟥 Memory pressure — see `MemoryPressurePolicy`. Kept next to the stop
    /// blink because they share the menu bar icon and must not fight over it:
    /// the red plate is drawn *behind* whatever icon the transcription state
    /// already chose, so both stay readable at once.
    private var memoryBlinkTimer: Timer?
    private var memoryBlinkOn: Bool = false
    private var isMemoryHurting: Bool = false
    private var isTranscribing: Bool = false
    private var isTranscriptionStale: Bool = false
    /// 🟢/🟠/🟥 What the 🎙️ menu's choice says whisper should do.
    private var powerState: TranscriptionController.State = .transcribing
    /// 🟥 Stopped from the menu: nothing runs.
    private var isTranscriptionPausedByBattery: Bool { powerState == .stopped }
    /// 🟠 Microphones to disk, transcribed when 🟢 again.
    private var isRecordingOnBattery: Bool { powerState == .recording }
    /// 🟠 Listening: nothing on disk yet, records by itself on voice.
    private var isListeningOnBattery: Bool { powerState == .listening }
    /// The 🟢/🟠/🟥 rows' clicks.
    var onTranscriptionChoice: ((TranscriptionController.Choice) -> Void)?
    private var transcribeSource: String = ""
    private var availableSources: [String] = []
    /// `auto`, or one of `MicRoster.ids`. See `setChosenMic`.
    private var chosenMic: String = MicPreference.automatic

    /// The 🎬 row. Its title is a **readout** — minutes and dollars — so it is
    /// repainted by `setLiveCaptions` on every state change and once a second
    /// while the menu is open.
    private var liveCaptionsItem: NSMenuItem!
    private var voiceRecordItem: NSMenuItem!
    private var summaryItem: NSMenuItem!
    private var wsConnected: Bool = false
    private var sessionActive: Bool = false
    private(set) var tailItem: NSMenuItem!
    private var backlog = BacklogStatus()
    private weak var backlogItem: NSMenuItem?
    /// When the oldest battery recording still on disk began (`BacklogStatus.oldestWaiting`).
    var onBacklogWaiting: (() -> Date?)?
    private(set) var fluxInboxItem: NSMenuItem!

    private(set) var resumeItem: NSMenuItem!
    /// ☕️ Break duration rows, with their plain titles — one of them gets the 👈.
    private var breakDurationItems: [(item: NSMenuItem, title: String, minutes: Int)] = []

    /// When the last break ended (✕ or expiry). Persisted so the "Resumed Xm ago"
    /// clock survives an app restart mid-workshop.
    private static let kBreakEndedAt = "BreakTimer.lastEndedAt"
    var breakEndedAt: Date? {
        get {
            let t = UserDefaults.standard.double(forKey: Self.kBreakEndedAt)
            return t > 0 ? Date(timeIntervalSince1970: t) : nil
        }
        set {
            if let d = newValue {
                UserDefaults.standard.set(d.timeIntervalSince1970, forKey: Self.kBreakEndedAt)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.kBreakEndedAt)
            }
        }
    }

    // Callbacks wired in by AppDelegate
    var onQuit: (() -> Void)?
    var onToggleDarkMode: (() -> Void)?
    var onMonitor: (() -> Void)?

    /// 🎬 Live subtitles, clicked. One switch, both ways.
    var onToggleLiveCaptions: (() -> Void)?

    /// Once a second while the menu is open — for rows whose title is a clock.
    var onMenuTick: (() -> Void)?
    var onKillPort: ((Int) -> Void)?
    var onKillPortPrompt: (() -> Void)?
    var onTakeScreenshot: (() -> Void)?
    var onDisplayJoinLink: (() -> Void)?
    /// True while the Interact link banner is up — shown as a ✓ on its row.
    var isJoinLinkShown: (() -> Bool)?
    var onDisplayClipboardLink: (() -> Void)?
    /// True while the banner shows a clipboard link — the row stays up to take it down.
    var isClipboardLinkShown: (() -> Bool)?
    /// 📤 Mail the clipboard to Victor, subject "🔔 …" — the ⌘⌃M key's row.
    var onSendReminderMail: (() -> Void)?
    /// 📝 Ask Chrome to clone, rename and publish this session's feedback form.
    var onPublishFeedbackForm: (() -> Void)?
    /// ⌘⌃K, from the event tap — the catalog has no menu row of its own.
    var onOpenCatalog: (() -> Void)?
    var onOpenCalendar: (() -> Void)?
    var onOpenGmail: (() -> Void)?
    var onTileTerminals: (() -> Void)?
    var onPickSource: ((String) -> Void)?
    var onTailPreview: (() -> String?)?
    /// `80 %` / `— no TX` for the Transcribing row when the DJI is the input.
    var djiMenuSuffix: (() -> String?)?
    var onMenuOpened: (() -> Void)?
    var onAppendClipboardToNotes: (() -> Void)?
    /// 🎙️ The transcript picker — a menu row since it gave up ⌘⌃V.
    var onTranscriptPicker: (() -> Void)?
    /// 🤖 The same clipboard, filed as an agent prompt instead of a note.
    var onAppendClipboardAsPrompt: (() -> Void)?
    /// 🤖 Open the prompt-history panel — the last 7 days of intercepted
    /// prompts, each with a Send button.
    var onPromptHistory: (() -> Void)?
    /// 📋 Open the ⌘⇧V clipboard-history bezel from the menu.
    var onClipboardHistory: (() -> Void)?
    var onBreak: ((Int) -> Void)?
    /// ☕️ until :30 — a break that ends on that moment (`BreakSnap`).
    var onBreakUntil: ((Date) -> Void)?
    /// ⏱️ Timer — (re)start the count-up stopwatch from zero.
    var onStopwatch: (() -> Void)?
    /// A country picked from the 🌍 submenu — persists the day-scoped selection and
    /// repaints a showing Break overlay in that timezone.
    var onPickCountry: ((BreakCountry) -> Void)?
    var onEmojiOverlayEnabledChanged: ((Bool) -> Void)?
    /// 🏠 Home Wi-Fi. Unlike Victor Insomnia's kernel flag this cannot fail — there is no privileged flag
    /// to be refused, just an assertion this process owns — so it returns
    /// nothing and the tick follows the click.
    var onHomeAwakeEnabledChanged: ((Bool) -> Void)?
    /// Force one Flux-inbox poll now, bypassing the power gate.
    var onCheckTaskInbox: (() -> Void)?
    /// Current `(last real inbox read, agents launched so far)` for the 📬 title.
    var onTaskInboxStatus: (() -> (lastCheck: Date?, launches: Int))?

    // 🌍 Break country picker (parent row + its submenu of training countries).
    private var countryItem: NSMenuItem!
    private var countrySubmenu: NSMenu!

    private var portHistoryURL: URL { PortKiller.portsFileURL }

    func setup() {
        loadPortHistory()
        buildMenu()
        setupStatusItem()
    }

    // MARK: - Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Named, so its slot no longer depends on creation order (📡 is now created first).
        statusItem.autosaveName = "victor-v"
        guard let button = statusItem.button else { return }
        button.image = makeLogoIcon(badge: nil)
        statusItem.menu = menu
        backgroundJobs.onFailingChanged = { [weak self] rows in
            self?.statusItem.button?.toolTip = rows.isEmpty ? nil
                : (["⏰ Background job failing:"] + rows + ["All jobs: 💬 → ⏰ Background jobs"]).joined(separator: "\n")
        }
        // 🎙️ Created after the V, so macOS puts it just left of it.
        micStatusItem = MicStatusItem(fill: { [weak self] menu in self?.fillMicMenu(menu) },
                                      onDefaultInputChange: { [weak self] in self?.refreshMicItem() })
        VictorMicLink.shared.start()
        // The microphone is drawn in the menu bar's own ink (`makeMicIcon`), baked
        // into a bitmap beside a colour badge — so a bar that turns light or dark
        // (wallpaper, appearance) needs the picture drawn again.
        // Only when light↔dark really flips: KVO also fires when the button's image is
        // set, and `refreshMenuIcon` sets it — unguarded, that was an endless loop
        // (100 % of a core and the menu bar redrawn non-stop, 2026-11-13).
        appearanceObservation = button.observe(\.effectiveAppearance) { [weak self] button, _ in
            let name = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            DispatchQueue.main.async {
                guard let self, name != self.lastBarAppearance else { return }
                self.lastBarAppearance = name
                self.refreshMenuIcon()
            }
        }
    }
    private var appearanceObservation: NSKeyValueObservation?
    private var micStatusItem: MicStatusItem?
    private var lastBarAppearance: NSAppearance.Name?

    // MARK: - Menu Building

    private func buildMenu() {
        menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        // Kill… submenu (8080 is included as a regular entry inside)
        let killItem = NSMenuItem(title: "☠️ Kill by port…", action: nil, keyEquivalent: "")
        killItem.isEnabled = true
        killSubmenu = NSMenu()
        killItem.submenu = killSubmenu
        // In 👩🏻‍💻 Extras from 2026-09-23, back at the top level since 2026-10-29
        // (Victor) — added next to 📬 Check Inbox further down.

        // ☕️ Break — countdown "watch" overlay. The seven durations used to be
        // seven FLAT rows carrying the same "Break: " prefix seven times; they are
        // now one ☕️ Break parent with the durations inside, so the top level reads
        // as a list of features instead of a list of one feature's arguments. Inside
        // the submenu the prefix is redundant (the parent already said "Break"), so
        // each row is just its duration — and the emoji says which KIND of break it
        // is: ☕️ for the coffee-length ones, 🍽️ from 30 min up, where the room
        // actually goes to eat.
        breakItem = NSMenuItem(title: "☕️ Break", action: nil, keyEquivalent: "")
        breakItem.isEnabled = true
        breakSubmenu = NSMenu()
        breakSubmenuHolder = breakItem
        breakSubmenu.autoenablesItems = false
        breakSubmenu.delegate = self             // only to stamp `breakSubmenuOpenedAt`
        breakItem.submenu = breakSubmenu
        let breakDurations: [(String, Int)] = [
            ("☕️ 1 minute", 1),
            ("☕️ 2 minutes", 2),
            ("☕️ 5 minutes", 5),
            ("☕️ 10 minutes", 10),
            ("☕️ 12 minutes", 12),
            ("☕️ 15 minutes", 15),
            ("🍽️ 30 minutes", 30),
            ("🍽️ 45 minutes", 45),
            ("🍽️ 1 hour", 60),
        ]
        for (title, minutes) in breakDurations {
            let item = NSMenuItem(title: title, action: #selector(breakAction(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            item.representedObject = minutes
            breakSubmenu.addItem(item)
            breakDurationItems.append((item, title, minutes))
        }
        // ⏱️ Timer, under a line (2026-10-06, Victor): the same watch counting UP
        // from zero, to measure how long something took. It lives with the breaks
        // because it IS the break watch — same drag, resize, zoom, ⏸ and ✕.
        breakSubmenu.addItem(.separator())
        let stopwatchItem = NSMenuItem(title: "⏱️ Timer", action: #selector(stopwatchAction), keyEquivalent: "")
        stopwatchItem.target = self
        stopwatchItem.isEnabled = true
        breakSubmenu.addItem(stopwatchItem)
        menu.addItem(breakItem)

        // 🌍 Where I am this week — the same day-scoped country the Break overlay
        // renders its finish time in (`BreakCountry`), pickable WITHOUT a break
        // being up: the flag/time row in the overlay only exists while a countdown
        // is showing, so before the first break of a trip there was nowhere to say
        // "I'm in Amsterdam today". The parent's title carries the pick's whole
        // point — the flag and what time it is THERE right now — because that is
        // the number being read off the projector when the break ends.
        countryItem = NSMenuItem(title: "Country", action: nil, keyEquivalent: "")
        countryItem.isEnabled = true
        countrySubmenu = NSMenu()
        countrySubmenu.autoenablesItems = false
        countryItem.submenu = countrySubmenu
        // **Inside ☕️ Break, under a line** (2026-09-23, Victor): the country
        // is only ever read to know when a break ends, so it lives with the
        // breaks rather than on a top-level row of its own.
        breakSubmenu.addItem(.separator())
        breakSubmenu.addItem(countryItem)

        // ⏱️ Resumed, above the line with the break it follows (2026-09-23,
        // Victor) — it answers "when did the last break end".
        resumeItem = addItem("⏱️ Resumed -", action: nil)
        resumeItem.isEnabled = false

        // **🎙️ The voice rows live in the mic item's menu** (2026-11-20, Victor:
        // *"transcribing, summary, fact check, live captions, record voice —
        // totul sub meniul de microfon, pentru că sunt legate de voce"*). They
        // are built here, as before, but never added to this menu: `fillMicMenu`
        // puts them on the 🎙️ item, top to bottom in the order built below.
        // Transcribe status row (read-only; opens the transcription submenu).
        // Transcription runs automatically on AC — no manual start/stop here.
        transcribeItem = voiceItem("🎙️ Transcribing", action: nil)

        // 🐕 Tail (was Monitor). Its title is a readout OF the transcription —
        // "🐕 Tail 2 minutes ago" answers how fresh the transcript is — so it sits
        // right under the row that says whether transcription is running. Top
        // level of the 🎙️ menu since 2026-11-20 (Victor: *"tail iese top level"*);
        // it was alone in the Transcribing submenu once raw capture and the voice
        // corpus were deleted, and a submenu for one row is a click for nothing.
        tailItem = NSMenuItem(title: "🐕 Tail", action: #selector(monitorAction), keyEquivalent: "")
        tailItem.target = self
        tailItem.isEnabled = true

        // 🎙️ The transcript picker (`TranscriptPasteController`): the last 60 s
        // of speech, distilled by claude into five things worth pasting, the
        // chosen one landing on the clipboard.
        //
        // **This row exists because the feature lost ⌘⌃V** on 2026-09-17 to the
        // clipboard→notes append, and a hotkey was its only entry point. It
        // carries no key equivalent because it now genuinely has no key — the
        // one thing a menu row must never do is promise one.
        //
        // The 60 s is in the title because the window is the whole contract.
        //
        // The title ends in **→ 📋** because the pasteboard is the whole point
        // and nothing else in this menu says so: every other row here *does*
        // something you then watch happen, and this one leaves you holding a
        // clipboard you have to remember to spend. The emoji is also what the
        // bottom-left confirmation pill opens with, so the row and its receipt
        // read as the same gesture.
        summaryItem = voiceItem("💬 Last 1m summary ⇒ 📋", action: #selector(transcriptPickerAction))

        // 🔬 Fact-check last 30 s / last 1 min lived here until 2026-11-25 (Victor:
        // *"scoate fact check menu entries din victor-mac"*): Walkie Talkie's ⚡
        // question offers the last 30/60 s itself, pulled from `GET /transcript/tail`
        // (`RecentSpeech`).

        // 🎬 Live subtitles — the band across the bottom of the projector,
        // fed by ElevenLabs Scribe v2 Realtime **only while it is on**.
        //
        // **Top level, and not inside 💬 Transcribing**, although both are
        // speech. That submenu is the continuous, local, free one and everything
        // in it is a *setting* of it; this is a feature you fire, watch, and
        // turn off — and it is the one row in this menu that spends money while
        // it sits there. Nesting it under the other would read as "the same
        // thing, turned up", which is the one thing it must not be taken for.
        //
        // Directly under the two rows that also act on what was just said, for
        // their reason: the eye looking for anything to do with the room's
        // speech should find all three together.
        liveCaptionsItem = voiceItem("🎬 Live Captions", action: #selector(toggleLiveCaptionsAction))

        // ⏺️ Record voice — the room's voices into an .m4a in ~/Downloads, from
        // the mic transcription hears (`VoiceRecorder`). Same group, same reason:
        // it acts on the room's speech. While it runs, a big red dot + clock stands in
        // the menu bar and is the stop button; this row says so too.
        voiceRecordItem = voiceItem(VoiceRecordMenu.start, action: #selector(toggleVoiceRecordingAction))

        // 📬 Check task inbox — the manual override for the poller's power
        // gate. Scheduled polls only run on AC, so while unplugged this item is
        // the ONLY way an email ever becomes a task. Its title carries the two
        // facts worth knowing at a glance: how long since the inbox was
        // actually read, and how many agents have been launched from it.
        // In 👩🏻‍💻 Extras from 2026-09-23, back at the top level since
        // 2026-09-25 (Victor: *"move check inbox top level"*) — built here,
        // added under 🛜 Auto Mobile Hotspot.
        fluxInboxItem = NSMenuItem(title: FluxInboxMenu.base, action: #selector(checkTaskInboxAction), keyEquivalent: "")
        fluxInboxItem.target = self
        fluxInboxItem.isEnabled = true

        // Screenshot — ONE item for one key. Clicking it takes the whole screen
        // (a click cannot be held); the title is where the other half of the
        // shortcut is taught, since a hold is the one gesture nothing on screen
        // reveals. A second item for the crop would have been a row you can
        // never usefully click, explaining a key you already have.
        // In 👩🏻‍💻 Extras since 2026-09-23 (Victor) — ⌃P is the way in.
        let screenshotItem = NSMenuItem(title: "📸 Screenshot (hold to crop)", action: #selector(takeScreenshotAction), keyEquivalent: "p")
        screenshotItem.target = self
        screenshotItem.isEnabled = true
        screenshotItem.keyEquivalentModifierMask = .control

        menu.addItem(.separator())

        // 🟥 Why the icon is flashing. A red menu bar with no explanation is a
        // puzzle, and the answer ("the compressor is eating a core") is not one
        // anybody guesses. Hidden entirely while the machine is comfortable —
        // same rule as the feedback row below: a row that says nothing is noise
        // on a menu read at a glance.
        memoryPressureItem = addItem("", action: #selector(openActivityMonitorAction))
        memoryPressureItem.isHidden = true

        // WS status / join link — single unified item (state applied by refreshWsItem below)
        wsStatusItem = addItem("", action: nil)
        // 📝 Generate Feedback Form, right under the Interact Link (2026-09-29,
        // Victor) — both are things the room is shown, so they sit together.
        // refreshWsItem hides it outright outside a session.
        // 🤖 The AI survey, one row with its three gestures inside (2026-12-16).
        surveyItem = addItem("🤖 AI Survey", action: nil)
        let survey = NSMenu()
        survey.autoenablesItems = false
        func surveyRow(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            survey.addItem(item)
            return item
        }
        surveyStartItem = surveyRow("▶️ Start", #selector(startSurveyAction))
        surveyResultsItem = surveyRow("📊 Show results", #selector(toggleSurveyResultsAction))
        surveyStopItem = surveyRow("⏹️ Stop", #selector(stopSurveyAction))
        surveyItem.submenu = survey
        training.onChange = { [weak self] in self?.refreshWsItem() }
        feedbackFormItem = addItem("📝 Generate Feedback Form", action: #selector(publishFeedbackFormAction))
        // ⏹️ One slip would close the room's pages: the click that counts is in the submenu.
        stopSessionItem = addItem("⏹️ Stop session", action: nil)
        stopSessionItem.submenu = confirmation("Yes, stop it for everyone", #selector(stopSessionAction))
        // 🔗 Display clipboard link ⧈ is back on the top level (2026-10-07,
        // Victor: copied a link, couldn't find the row in 👩🏻‍💻 Extras), but only
        // while the clipboard holds an http(s) link or the banner shows one —
        // refreshClipboardLinkItem hides it otherwise.
        clipboardLinkItem = addItem("🔗 Display clipboard link ⧈", action: #selector(displayClipboardLinkAction))
        clipboardLinkItem.isHidden = true
        // A line separates the room's links from the clipboard rows below.
        menu.addItem(.separator())
        // 📤 Mail clipboard to myself lives in 👩🏻‍💻 Extras since 2026-09-23
        // (Victor) — ⌘⌃M is how it is reached, the row is only its legend.
        // The Gmail "TO DO" draft that used to sit here is gone (2026-09-14),
        // and with it `GmailCompose`. It lost ⌘⌃M to the row above in
        // 2026-09-08 — the two were the same gesture and the sent one won — and
        // the row it kept afterwards never answered the question it was left
        // with: a draft waiting in a Chrome window is the same note, unfinished.
        //
        // 📝/🤖 The two clipboard→notes rows went back into 👩🏻‍💻 Extra on
        // 2026-10-05 (Victor: "ascunde clipboard > notes și clipboard > prompt
        // în Extras"): ⌘⌃V and ⌘⌃P are how they are reached, and the top level
        // had grown long. They had been promoted here as the block answering
        // "what is on the clipboard and where does it go".
        let appendNotesItem = NSMenuItem(title: "📝 Clipboard ↗ Notes", action: #selector(appendClipboardToNotesAction), keyEquivalent: "")
        appendNotesItem.target = self
        // ⌘⌃V since 2026-09-17, taken from the 🎙️ picker above — the append is
        // the everyday half of that pair, and ⌘⌃ is where this app's everyday
        // keys live (⌘⌃S is the same append for the selection). Advertised
        // only: the tap swallows ⌘⌃V before AppKit could match the equivalent.
        appendNotesItem.keyEquivalent = "v"
        appendNotesItem.keyEquivalentModifierMask = [.command, .control]

        // The 🤖 sibling: the same clipboard, filed as an agent PROMPT, which is
        // what puts it on the participants' Prompts tab. ⌘⌃P does this from the
        // keyboard and prefers the *selection* when there is one — a menu click
        // cannot capture the previous app's selection (the menu holds the
        // focus), so this row stays the clipboard-only half.
        //
        // The key is nevertheless **advertised** here (2026-09-16), like ⌘⌃M on
        // the mail row above: a menu is where a shortcut is learned, and a row
        // whose whole point is "this is the 🤖 gesture" was the one row not
        // saying which key performs it. It is only a label — the event tap
        // swallows ⌘⌃P before AppKit could match a menu equivalent, so the row
        // can never fire a second time — and the tooltip carries the one
        // difference between the two ways in.
        let appendPromptItem = NSMenuItem(title: "🤖 Clipboard ↗ Prompts", action: #selector(appendClipboardAsPromptAction), keyEquivalent: "")
        appendPromptItem.target = self
        appendPromptItem.keyEquivalent = "p"
        appendPromptItem.keyEquivalentModifierMask = [.command, .control]
        appendPromptItem.toolTip = "⌘⌃P does the same from the keyboard, with the selection when there is one."

        // 🤖 The prompts that got away. The offer pill under the same 🤖 marker
        // asks once and gives up after 9.5 s — and a prompt typed mid-sentence
        // in front of a room is exactly the one nobody hovers in time. This row
        // opens the week's list, where every one of them still has a live Send
        // button. Deliberately no shortcut: it is read between topics, never
        // mid-gesture, and the ⌘⌃ sheet is already full.
        let promptHistoryItem = addItem("🤖 Last Prompts ↗…", action: #selector(promptHistoryAction))
        promptHistoryItem.toolTip = "Today's intercepted prompts — send the ones the room never saw."

        // 📋 The history behind all of the above: the last 40 things that
        // passed through the clipboard, **images included**, which is the whole
        // reason it exists (Flycut, which this replaces, keeps text only). The
        // key is advertised and is again only a label — the tap swallows ⌘⇧V —
        // and a click opens the same bezel in its clipboard-only mode: there is
        // no held ⌘ to release, so a menu-opened pick lands on the clipboard
        // and is pasted by hand, into the window Victor chooses afterwards.
        // …and since 2026-09-22 it lives in 👩🏻‍💻 Extra (Victor: *"clipboard
        // history să meargă în extras"*): ⌘⇧V is how it is reached, and the row
        // was only ever the legend for it.

        menu.addItem(.separator())

        // ⭐️ Effects moved out (2026-09): the whole submenu — `effectPairs`, the
        // silent fixed-duration rule, the BT wake-tone shift — now lives in the
        // Victor Effects menu bar (🎆), next to the animator it drives. A second
        // copy of it here would be a menu that fires effects this process can no
        // longer see the end of.

        // Extra submenu
        let extraItem = NSMenuItem(title: "👩🏻‍💻 Extras", action: nil, keyEquivalent: "")
        extraItem.isEnabled = true
        let extraSubmenu = NSMenu()
        extraItem.submenu = extraSubmenu

        // **Moved in on 2026-09-23** (Victor, one row at a time): ☠️ Kill by
        // port, 📬 Check Inbox, 📸 Screenshot, 📤 Mail clipboard — rows reached
        // by their keys or once a day, which the top level no longer spends a
        // line on.
        // The key is only advertised — the event tap swallows ⌘⌃M before AppKit
        // could match a menu equivalent, so the row cannot fire the send twice.
        let reminderMailItem = NSMenuItem(title: "📤 Mail clipboard to myself", action: #selector(sendReminderMailAction), keyEquivalent: "m")
        reminderMailItem.keyEquivalentModifierMask = [.command, .control]
        reminderMailItem.target = self
        reminderMailItem.isEnabled = true

        let historyItem = NSMenuItem(title: "📋 Clipboard History…", action: #selector(clipboardHistoryAction), keyEquivalent: "v")
        historyItem.keyEquivalentModifierMask = [.command, .shift]
        historyItem.target = self
        historyItem.isEnabled = true
        historyItem.toolTip = "Hold ⌘⇧ and tap V to walk back through what you copied — text and images."

        // 📝 Paste Clipboard to Notes (⌃⌥V) and its 🤖 prompt sibling are NOT
        // here any more — they sit at the top level with the other clipboard
        // rows (2026-09-14).

        // 🖱️ Reconnect Mouse was removed on 2026-09-23 (Victor: *"scoate
        // featureul"*) — `MouseReconnect`, its test route and its doc with it;
        // `git log -- Sources/VictorAddons/MouseReconnect.swift` brings it back.

        // **Two cheat-sheets, two switches** (2026-09-23, Victor): the ⌥ emoji
        // layers and the ⌘⌃ shortcut sheet were one `Emoji Overlay` tick, which
        // turned off the menu of shortcuts along with the emoji. The key each
        // one is held with is right-aligned after the name — a modifier on its
        // own cannot be a key equivalent, so it is text.
        emojiOverlayItem = NSMenuItem(title: "", action: #selector(toggleEmojiOverlayAction), keyEquivalent: "")
        emojiOverlayItem.attributedTitle = Self.withHoldKey("😀 Emoji Overlay", "⌥")
        emojiOverlayItem.target = self
        emojiOverlayItem.isEnabled = true
        emojiOverlayItem.state = KeymapOverlaySettings.isEnabled ? .on : .off

        commandOverlayItem = NSMenuItem(title: "", action: #selector(toggleCommandOverlayAction), keyEquivalent: "")
        commandOverlayItem.attributedTitle = Self.withHoldKey("⌨️ Command Overlay", "⌘⌃")
        commandOverlayItem.target = self
        commandOverlayItem.isEnabled = true
        commandOverlayItem.state = KeymapOverlaySettings.isCommandEnabled ? .on : .off

        // 🟡 Cursor Glow is gone (2026-09-14), together with `CursorGlow.swift`
        // and its stored setting: it was an experiment — a panel chasing the
        // pointer 30 times a second to fake a glow macOS has no API for — and
        // it never became something a workshop actually needed.

        // 🔄 Reverse Mouse Wheel — the Scroll Reverser replacement. It breaks
        // "the menu is not a second cheat-sheet" for the reason the 🔴 raw-audio
        // row does: there is no key to teach and no other place the state
        // appears. It is also the one row here whose **default is on**, because
        // it stands in for a utility that was already on.
        scrollReversalItem = NSMenuItem(title: "🔄 Reverse Mouse Wheel", action: #selector(toggleScrollReversalAction), keyEquivalent: "")
        scrollReversalItem.target = self
        scrollReversalItem.isEnabled = true
        scrollReversalItem.state = ScrollReversalSettings.isEnabled ? .on : .off

        // 🧠 Show Brain Battery (`BrainBatteryIndicator`) — the room's attention
        // as its own menu bar battery. Default on, like the wheel above: a tick
        // is the only way to make an item that is always there go away.
        brainBatteryItem = NSMenuItem(title: "🧠 Show Brain Battery", action: #selector(toggleBrainBatteryAction), keyEquivalent: "")
        brainBatteryItem.target = self
        brainBatteryItem.isEnabled = true
        brainBatteryItem.state = BrainBatterySettings.isEnabled ? .on : .off

        // 🪞 Virtual Desktop (+ its Auto-start) left for Victor Mirror's own 🪞 menu
        // on 2026-10-26: a redeploy of this app killed the invisible screen, and
        // with it the share running on it.

        // 🔋 Claude prevents sleep left this submenu for the **top level** on
        // 2026-09-17 — see the row itself, further down.

        // 🏠 Home Wi-Fi keeps the screen on. It was next to 🔋 while that one
        // was here, and the two are still the pair about the Mac staying up —
        // deliberately worded to name a *different* subject: 🔋 is Claude
        // holding the lid open, this is the home network holding the screen
        // lit. The label says "screen", not
        // "Mac", because that is the whole of what it does — the screen saver
        // never starts, so the lock that follows it never starts either, while
        // ⌃⌘Q keeps working.
        //
        // The SSID is not in the label. It lives in `HomeAwake.ssids`, and a
        // label naming one network would go stale the day a second one is added.
        //
        // Top level since 2026-10-29 (Victor), next to 📬 Check Inbox; its tick is
        // in the title, because a native `.state` tick pulls the row out of the
        // column its emoji-titled neighbours start in (see `emojiIcon`).
        homeAwakeItem = NSMenuItem(title: Self.ticked(Self.homeAwakeTitle, HomeAwakeSettings.isEnabled), action: #selector(toggleHomeAwakeAction), keyEquivalent: "")
        homeAwakeItem.target = self
        homeAwakeItem.isEnabled = true
        homeAwakeItem.toolTip = "While on \(HomeAwakeSettings.ssids.joined(separator: " / ")) the screen never idles, so it never locks itself. ⌃⌘Q and the lid still lock it."

        // Dark Mode (⌘⌃⌥D) — a checkbox like every other row in here
        // (2026-09-14). It toggles a state, and a toggle that does not tick
        // reads as an action, which is what makes you click it just to find out
        // which way it goes. The tick is repainted on every menu open from the
        // LIVE system appearance rather than from `DarkModeToggle`'s cache: that
        // cache only knows about the flips this process made, and System
        // Settings (or another Mac's sync) flips it too.
        //
        // ⚫ prefix (2026-09-15): every other row here opens with an emoji —
        // this was the one bare title in the submenu, relying on the native
        // checkmark alone to read as a toggle at a glance.
        darkModeItem = NSMenuItem(title: "⚫ Dark Mode", action: #selector(toggleDarkModeAction), keyEquivalent: "d")
        darkModeItem.keyEquivalentModifierMask = [.command, .control, .option]
        darkModeItem.target = self
        darkModeItem.isEnabled = true
        darkModeItem.state = DarkModeToggle.isDarkNow() ? .on : .off

        // 🪟 Window placement (`WindowScreenMove`, 2026-10-05) — legend rows
        // only, greyed (no action): the keys act on the window in front, and a
        // click from this menu would have no arrow to say which way. Victor
        // asked for them here (*"fă noile shortcuturi vizibile în Extras"*) once
        // Magnet, which used to own the gesture, was uninstalled. The shortcut
        // is in the title because a key equivalent can show one arrow, not four,
        // and has no glyph for fn.
        let windowHalfItem = NSMenuItem(title: "🪟 Window → half of screen    ⌃⌥⌘ ←→↑↓", action: nil, keyEquivalent: "")
        let windowScreenItem = NSMenuItem(title: "🪟 Window → next screen    fn⌃⌥⌘ ←→↑↓", action: nil, keyEquivalent: "")
        let windowFillItem = NSMenuItem(title: "🪟 Fill window ↔ restore    F3", action: nil, keyEquivalent: "")

        // **The Extras, grouped** (2026-09-23, Victor: *"grupează logic intrările
        // din Extras … cu ---- între"*). Built above in the order each was
        // written; added here in the order they are read — what the clipboard
        // holds, the two utilities, the keyboard's sheets, the screen, the
        // mouse, and what keeps this Mac and Claude up. (The phone's hotspot
        // left for the top level on 2026-09-25; ☠️ Kill by port, 🖥️ PowerPoint
        // Presenter View and 🏠 Home Wi-Fi on 2026-10-29.)
        let extraGroups: [[NSMenuItem]] = [
            [historyItem, reminderMailItem, screenshotItem, appendNotesItem, appendPromptItem],
            [emojiOverlayItem, commandOverlayItem],
            [darkModeItem, scrollReversalItem, brainBatteryItem],
            [windowHalfItem, windowScreenItem, windowFillItem],
        ]
        for (i, group) in extraGroups.enumerated() {
            if i > 0 { extraSubmenu.addItem(.separator()) }
            group.forEach(extraSubmenu.addItem)
        }

        // Gmail (⌘⌃G), Calendar (⌘⌃L), Tile (⌘⌃A), Terminal (⌘⌃T) and Claude in
        // ~/workspace (F8, ⌘⌃C) have no rows here: every one of those keys is
        // taught by the ⌘⌃ cheat-sheet you get by *holding* the modifiers, which
        // is both faster to reach than a submenu and shows all of them at once.
        // What stays is what the sheet can't replace: the toggles — state that
        // exists nowhere else on screen.
        //
        // The 🎅 per-repo claude launchers are gone too (2026-09-14).
        // `🎅 workspace` had already gone when ~/workspace/ai became
        // skills-private; `🎅 training-assistant` and `🎅 macos-addons` followed,
        // because a row per repo is a list that only ever grows, and F8 / ⌘⌃C
        // opens claude where the work is anyway.

        menu.addItem(fluxInboxItem)
        menu.addItem(killItem)
        menu.addItem(homeAwakeItem)
        menu.addItem(backgroundJobs.menuItem)

        menu.addItem(extraItem)

        // The screens-and-meetings section (Arrange Monitors, ◀ ASUS ▶, 🎥 Layout
        // Zoom, 🖥️ Presenter View, 🔊 Faceover, 🎞️ 60 Hz, 🔻 Retina Default, 🔊 Teams sound)
        // left for its own 📡 menu bar item on 2026-11-19 — `ScreenShareMenu`,
        // which is on the bar only while something is shared or about to be.
        menu.addItem(.separator())

        // 📕 Catalog has no row: ⌘⌃K opens it from the event tap and the ⌘⌃
        // cheat-sheet already teaches that key, so the menu line was a third
        // copy of something two other places say better.

        // The 🔥 agent-scolding row moved to the Victor Effects menu in 2026-09,
        // together with its overlay, its ⌃W tap and its sounds. See that app's
        // docs; nothing about it is left in this process.

        // 🔁 Restart has no row either: opening the app again (Spotlight, Finder,
        // Dock) relaunches it — `AppDelegate.applicationShouldHandleReopen` →
        // `AppRelaunch` — which is the gesture you reach for anyway when
        // something is wedged.

        // Version on its own disabled row, then Quit ⌘Q (2026-09-13). The build
        // timestamp used to be inlined into the Quit title to save a menu line;
        // Victor asked for the two to be separated, for cleanliness, the same
        // way in Victor Effects and Walkie Talkie.
        let versionItem = addItem("Built " + MenuBarManager.BUILD_TIME, action: nil)
        versionItem.image = Self.blankIcon
        versionItem.isEnabled = false

        // Quit carries the ⏻ SF Symbol as an *image*, the way Walkie Talkie's
        // Quit does — a text glyph was too narrow to sit in the same column as
        // the other rows' emojis, but an image drawn into the menu's icon box
        // lands exactly where those emojis start, so nothing shifts.
        let quitItem = addItem("Quit", action: #selector(quitApp))
        quitItem.image = MenuBarManager.symbolIcon("power")
        quitItem.keyEquivalent = "q"
        quitItem.keyEquivalentModifierMask = .command

        refreshWsItem()
    }

    /// An SF Symbol sized for a menu row's icon box. Template, so AppKit paints
    /// it in the menu's own text colour (and inverts it on the highlighted row).
    private static func symbolIcon(_ name: String) -> NSImage? {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let sized = image.withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) ?? image
        sized.isTemplate = true
        return sized
    }

    /// **One grid for the meeting section** (Victor, 2026-10-26: *"strict
    /// alineamentul meniurilor"*). macOS 26 aligns a menu **per section**: one
    /// drawn image in a section indents every title in it past the icon box, so a
    /// row whose icon is a leading *emoji in the title* starts its emoji where the
    /// neighbours' titles start, a box's width to the right. And a natively ticked
    /// row (`state = .on`) pulls its content back into the check mark's inset, so
    /// a ticked toggle and an unticked one no longer share a column either. The
    /// section with 🔊 Auto Share Faceover's and 🎥 Layout Zoom's drawn icons
    /// therefore gives **every** row an image — the emoji drawn into the icon box
    /// (`emojiIcon`), a transparent box for the build stamp (`blankIcon`) — and
    /// keeps its ticks in the **title** (`ticked`), the way the ✓ rows above
    /// already do and docs/menu-bar.md asks for.
    static func emojiIcon(_ emoji: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 13)])
            let bounds = text.size()
            text.draw(at: NSPoint(x: (rect.width - bounds.width) / 2, y: (rect.height - bounds.height) / 2))
            return true
        }
        image.isTemplate = false
        return image
    }

    /// A transparent icon box: a row with nothing to draw keeps its title in the column.
    static let blankIcon = NSImage(size: NSSize(width: 18, height: 18))

    /// A toggle's tick as part of its title, never `state` (see `emojiIcon`).
    static func ticked(_ title: String, _ on: Bool) -> String { title + (on ? "  ✓" : "") }

    static let homeAwakeTitle = "🏠 Home Wi-Fi keeps the screen on"


    @discardableResult
    private func addItem(_ title: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if action != nil {
            item.isEnabled = true
        }
        menu.addItem(item)
        return item
    }

    /// A row of the 🎙️ mic item's menu: built like `addItem`, added by `fillMicMenu`.
    private func voiceItem(_ title: String, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        return item
    }

    // MARK: - NSMenuDelegate

    /// Test hook: open the 💬 menu as a click would (so `menuWillOpen` runs
    /// and the rows are what Victor would see), and close it by itself after
    /// `seconds`. The close has to be armed BEFORE opening: while the menu
    /// tracks, the main queue is not drained, so a later "close" request can
    /// never reach it (a separate close route hung the HTTP server that way).
    ///
    /// `appearance` (`light` / `dark`) forces this app's appearance for the
    /// time the menu is open, so a row can be checked in both themes without
    /// flipping Victor's whole desktop; it is put back when the menu closes.
    func openMenuForTest(closeAfter seconds: TimeInterval, appearance: String? = nil) {
        // On the menu itself, not `NSApp.appearance`: a status item's menu
        // follows the menu bar, and ignored the app-wide override when tried.
        let previous = menu.appearance
        if let appearance {
            menu.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        }
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.menu.cancelTracking()
            if appearance != nil { self?.menu.appearance = previous }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
        statusItem.button?.performClick(nil)
    }

    /// Open the 💬 menu with the ☕️ Break submenu already unfolded, so a break
    /// length is one click away. Called when the ☕-voted UNTIL BREAK watch
    /// runs out (2026-10-22, Victor). Left untouched, it closes itself after
    /// `breakMenuTimeout`.
    ///
    /// The click runs from a run-loop block, never from inside a main-queue
    /// block: `performClick` only returns when the menu closes, and the main
    /// queue is serial, so a menu opened from one of its blocks held back every
    /// other `DispatchQueue.main` block until then — at zero that was both gongs
    /// and the watch's auto-close (2026-10-29, *"nu dispare timerul … nici gong,
    /// nimica"*). From a run-loop block the tracking loop drains the queue.
    func openBreakMenu(closeAfter seconds: TimeInterval = breakMenuTimeout) {
        openMenu(unfolding: breakItem, closeAfter: seconds)
    }

    private func openMenu(unfolding item: NSMenuItem?, closeAfter seconds: TimeInterval) {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            guard let self, !self.isMenuOpen else { return }   // a click would CLOSE an open menu
            self.unfoldOnOpen = item
            let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
                self?.menu.cancelTracking()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.statusItem.button?.performClick(nil)
            timer.invalidate()                   // performClick returns once the menu closed
        }
    }
    static let breakMenuTimeout: TimeInterval = 60

    /// Highlight a row (☕️ Break) and press → on it, the way the keyboard opens a
    /// submenu. `highlightItem:` is private NSMenu API (there is no public
    /// setter); the arrow is an `NSEvent` posted to this app's own queue, not a
    /// `CGEvent`, so it never reaches the HID tap `SyntheticInputWatch` listens on.
    private func unfold(_ item: NSMenuItem) {
        let highlight = NSSelectorFromString("highlightItem:")
        guard menu.responds(to: highlight) else { return }
        menu.perform(highlight, with: item)
        let arrow = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                           modifierFlags: [.numericPad, .function],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: 0, context: nil,
                                           characters: arrow, charactersIgnoringModifiers: arrow,
                                           isARepeat: false, keyCode: 124) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// **The same ☕️ Break submenu under another row** (2026-11-25, Victor: *"să pot da pauza
    /// și din meniul de creier depleted: același meniu (reuse, nu copy)"*). An `NSMenu` has one
    /// supermenu, so it moves: whichever menu is opening takes it — the 🧠 battery's on its
    /// `menuNeedsUpdate`, the 💬 one on its own.
    func lendBreakSubmenu(to item: NSMenuItem) {
        guard let breakSubmenu, breakSubmenuHolder !== item else { return }
        breakSubmenuHolder?.submenu = nil
        item.submenu = breakSubmenu
        breakSubmenuHolder = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === breakSubmenu {
            breakSubmenuOpenedAt = Date()
            refreshBreakRecommendation()   // also lent to other menus: the snap row is set here
            return
        }
        guard menu === self.menu else { return }
        isMenuOpen = true
        if let item = unfoldOnOpen {
            unfoldOnOpen = nil
            // After the menu is up and tracking, not inside willOpen.
            let t = Timer(timeInterval: 0.05, repeats: false) { [weak self] _ in self?.unfold(item) }
            RunLoop.main.add(t, forMode: .common)
        }
        onMenuOpened?()
        // The 🎤 DJI battery on the Transcribing row is read here, from the
        // USB monitor's last status — the row is only ever seen with the menu
        // open, so this is the one moment it has to be right.
        updateTranscribeTitle()
        refreshVoiceRecordItem()
        refreshWsItem()
        refreshTrainingState()
        refreshClipboardLinkItem()
        portRefreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshPortItems()
            // Lets a "checking…" click resolve to its real result without the
            // user having to close and reopen the menu.
            self?.updateFluxInboxItem()
            // The 🎬 row's title is minutes and dollars; held open for a minute
            // it would otherwise be quoting a number from when the menu opened.
            self?.onMenuTick?()
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isMenuOpen = false
        portRefreshTimer?.invalidate()
        portRefreshTimer = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        if let breakItem { lendBreakSubmenu(to: breakItem) }
        refreshDynamicItems()
    }

    private func refreshDynamicItems() {
        loadPortHistory()
        killSubmenu.removeAllItems()
        portItems = [:]

        // Always include 8080 first, then deduped port history.
        let allPorts = ([8080] + portHistory).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        for port in allPorts {
            let item = NSMenuItem(title: ":\(port)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            killSubmenu.addItem(item)
            portItems[port] = item
        }

        killSubmenu.addItem(.separator())
        let portItem = NSMenuItem(title: "New Port…", action: #selector(killPortPrompt), keyEquivalent: "")
        portItem.target = self
        killSubmenu.addItem(portItem)

        darkModeItem.state = DarkModeToggle.isDarkNow() ? .on : .off

        updateTranscribeTitle()
        updateTailItem()
        updateFluxInboxItem()

        refreshPortItems()
        refreshCountryItems()

        // Show up to 12h (a full workshop day); beyond that the value is stale.
        if let endedAt = breakEndedAt,
           case let elapsed = Int(Date().timeIntervalSince(endedAt)),
           (0...(12 * 3600)).contains(elapsed) {
            applyResumedTitle(RHTimerMonitor.formatElapsed(elapsed),
                              urgency: RHTimerMonitor.urgency(elapsed))
        } else {
            applyResumedTitle("⏱️ Resumed -", urgency: .fresh)
        }
        refreshBreakRecommendation()

    }

    /// 👈 next to the break length that fits the time since the last break
    /// (`BreakRecommendation`): 10 / 12 / 15 minutes. And ☕️ until :30 in place
    /// of the 12-minute row when the next :00 / :30 is 11–14 minutes away
    /// (`BreakSnap`); the finger meant for 12 then points at it.
    private func refreshBreakRecommendation() {
        let now = Date()
        let pick = BreakRecommendation.minutes(sinceBreakEnded: breakEndedAt.map { now.timeIntervalSince($0) })
        let zone = BreakCountry.savedToday().flatMap { TimeZone(identifier: $0.tz) } ?? .current
        let snap = BreakSnap.slot(now: now, timeZone: zone)
        for row in breakDurationItems {
            var title = row.title
            row.item.representedObject = row.minutes
            if row.minutes == 12, let snap {
                title = snap.title
                row.item.representedObject = snap.target
            }
            row.item.title = row.minutes == pick ? "\(title)  \(BreakRecommendation.finger)" : title
        }
    }

    /// Colour the "Resumed …" row once a break is due, so the glance is enough.
    ///
    /// It is drawn through `attributedTitle` because the item is **disabled** —
    /// it is a readout, nothing to click — and a disabled item's plain title is
    /// dimmed by AppKit, which is precisely the opposite of what a warning wants.
    /// An explicit foreground colour survives that dimming.
    ///
    /// The yellow is appearance-resolved for the same reason the menu-bar apple
    /// glyph is: `systemYellow` is legible on a dark menu and nearly invisible on
    /// a light one, so in light mode it becomes a dark amber instead.
    private func applyResumedTitle(_ title: String, urgency: RHTimerMonitor.Urgency) {
        resumeItem.title = title
        switch urgency {
        case .fresh:
            resumeItem.attributedTitle = nil
        case .due, .overdue:
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let color: NSColor = urgency == .overdue
                ? .systemRed
                : (dark ? .systemYellow : NSColor(calibratedRed: 0.62, green: 0.44, blue: 0.0, alpha: 1))
            resumeItem.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: color,
                             .font: NSFont.menuFont(ofSize: 0)])
        }
    }

    /// Rebuild the 🌍 country rows and re-read the clocks. Called on every menu
    /// open (`menuNeedsUpdate`), which is what keeps the "(now: HH:mm)" honest —
    /// a title written once at build time would be showing the hour the app was
    /// last launched.
    private func refreshCountryItems() {
        let selected = BreakCountry.loadSelected()
        countryItem.title = "\(selected.flag) \(selected.name) (now: \(selected.nowLabel()))"

        countrySubmenu.removeAllItems()
        for c in BreakCountry.trainingCountries {
            let item = NSMenuItem(title: "\(c.flag) \(c.name)", action: #selector(pickCountryAction(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = true
            item.representedObject = c.tz
            item.state = (c.tz == selected.tz) ? .on : .off
            countrySubmenu.addItem(item)
        }
    }

    private func refreshPortItems() {
        let allPorts = ([8080] + portHistory).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
        for port in allPorts {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let proc = MenuBarManager.processName(forPort: port)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    guard let item = self.portItems[port] else { return }
                    if let proc = proc {
                        item.title = ":\(port) \(proc)"
                        item.isEnabled = true
                        item.action = #selector(self.killHistoricalPort(_:))
                        item.tag = port
                        item.target = self
                    } else {
                        item.title = ":\(port)"
                        item.isEnabled = false
                    }
                }
            }
        }
    }

    private static func processName(forPort port: Int) -> String? {
        let pidOut = runShell("/usr/sbin/lsof", args: ["-ti", ":\(port)"])
        guard let pid = pidOut.split(separator: "\n")
            .map({ String($0).trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty }) else { return nil }
        let comm = runShell("/bin/ps", args: ["-p", pid, "-o", "comm="]).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = URL(fileURLWithPath: comm).lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func runShell(_ path: String, args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        try? p.run()
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    // MARK: - Actions

    @objc private func monitorAction() {
        onMonitor?()
    }

    @objc private func toggleVoiceRecordingAction() { VoiceRecorder.shared.toggle() }

    func refreshVoiceRecordItem() {
        guard let voiceRecordItem else { return }
        let on = VoiceRecorder.shared.isRecording
        voiceRecordItem.title = on ? VoiceRecordMenu.stop : VoiceRecordMenu.start
        voiceRecordItem.toolTip = on
            ? "Stop, save the .m4a and show it in Finder (the red dot in the menu bar does the same)."
            : "Record the mic transcription hears, noise-filtered through 🪄 Victor Noiseless, into ~/Downloads; a big red dot appears in the menu bar — click it to stop."
    }

    /// The `MicRoster` pattern of the mic transcription last reported, for
    /// `VoiceRecorder` to record the same one.
    func currentTranscribePattern() -> String? { MicRoster.byGlyph(transcribeSource)?.pattern }

    @objc private func toggleLiveCaptionsAction() {
        onToggleLiveCaptions?()
    }

    /// - Parameter title: built by `LiveCaptionsController.menuTitle`, because
    ///   only it knows the elapsed minutes and the rate. The menu draws what it
    ///   is given and never computes a cost of its own — two places deciding
    ///   what a feature costs is how a row comes to disagree with an invoice.
    func setLiveCaptions(on: Bool, title: String) {
        guard liveCaptionsItem != nil else { return }
        liveCaptionsItem.title = Self.ticked(title, on)
    }

    @objc private func toggleDarkModeAction() {
        onToggleDarkMode?()
    }

    @objc private func toggleCommandOverlayAction() {
        let enabled = !KeymapOverlaySettings.isCommandEnabled
        KeymapOverlaySettings.isCommandEnabled = enabled
        commandOverlayItem.state = enabled ? .on : .off
        onEmojiOverlayEnabledChanged?(enabled)
    }

    /// `name` then, right-aligned in grey, the modifier the sheet is held with.
    private static func withHoldKey(_ name: String, _ key: String) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .right, location: 250)]
        let out = NSMutableAttributedString(string: name + "\t", attributes: [.font: font, .paragraphStyle: style])
        out.append(NSAttributedString(string: key, attributes: [
            .font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]))
        return out
    }

    @objc private func toggleEmojiOverlayAction() {
        let enabled = !KeymapOverlaySettings.isEnabled
        KeymapOverlaySettings.isEnabled = enabled
        emojiOverlayItem.state = enabled ? .on : .off
        onEmojiOverlayEnabledChanged?(enabled)
    }

    /// 🔄 Reverse Mouse Wheel. Unlike its neighbours this notifies nobody: the
    /// event tap reads `ScrollReversalSettings` itself, on the scroll it is
    /// holding, so there is no second copy of the answer to keep in step and no
    /// window in which the tick and the wheel disagree.
    @objc private func toggleScrollReversalAction() {
        let enabled = !ScrollReversalSettings.isEnabled
        ScrollReversalSettings.isEnabled = enabled
        scrollReversalItem.state = enabled ? .on : .off
    }

    /// 🧠 Show Brain Battery: the setting, then the item appears or goes.
    @objc private func toggleBrainBatteryAction() {
        let enabled = !BrainBatterySettings.isEnabled
        BrainBatterySettings.isEnabled = enabled
        brainBatteryItem.state = enabled ? .on : .off
        onToggleBrainBattery?(enabled)
    }

    /// 🏠 Home Wi-Fi keeps the screen on. The tick means "armed and watching",
    /// not "holding right now" — same contract as 🔋 next door, where a ticked
    /// row with nothing working is the honest state. Which of the two it is at
    /// this instant is in `GET /test/home-awake` (`at_home`, `holding`).
    @objc private func toggleHomeAwakeAction() {
        let enabled = !HomeAwakeSettings.isEnabled
        homeAwakeItem.title = Self.ticked(Self.homeAwakeTitle, enabled)
        onHomeAwakeEnabledChanged?(enabled)
    }

    @objc private func takeScreenshotAction() {
        onTakeScreenshot?()
    }

    @objc private func displayJoinLinkAction() {
        onDisplayJoinLink?()
    }

    @objc private func killHistoricalPort(_ sender: NSMenuItem) {
        killPort(sender.tag)
    }

    @objc private func killPortPrompt() {
        onKillPortPrompt?()
    }

    @objc private func publishFeedbackFormAction() {
        onPublishFeedbackForm?()
    }

    @objc private func displayClipboardLinkAction() {
        onDisplayClipboardLink?()
    }

    @objc private func sendReminderMailAction() {
        onSendReminderMail?()
    }

    @objc private func appendClipboardToNotesAction() {
        onAppendClipboardToNotes?()
    }

    @objc private func appendClipboardAsPromptAction() {
        onAppendClipboardAsPrompt?()
    }

    @objc private func transcriptPickerAction() {
        onTranscriptPicker?()
    }

    @objc private func promptHistoryAction() {
        onPromptHistory?()
    }

    @objc private func clipboardHistoryAction() {
        onClipboardHistory?()
    }

    /// The window is named **Training Assistant** (2026-09-23, Victor) — among a
    /// dozen Terminal windows it is the one that must be found again, to watch
    /// its log or to stop it.
    /// The training-assistant daemon's host panel: the last row of the session submenu, for
    /// what stayed only there (a talk instead of a workshop, quizzes, debates…).
    static let hostLandingURL = URL(string: "http://127.0.0.1:1234/host")!

    @objc private func openHostLandingAction() {
        NSWorkspace.shared.open(Self.hostLandingURL)
    }

    private func startNewSession(_ name: String) {
        menu.cancelTracking()
        training.create(name: name) { [weak self] failure in
            if failure == nil { self?.newSessionRow.reset() }
            TrainingSessionDialogs.show(failure, title: "“\(name)” did not start")
        }
    }

    @objc private func resumeSessionAction(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? String else { return }
        training.resume(folder: folder) { TrainingSessionDialogs.show($0, title: "“\(folder)” did not resume") }
    }

    @objc private func startSurveyAction() {
        training.startSurvey { TrainingSessionDialogs.show($0, title: "The AI survey did not start") }
    }

    @objc private func toggleSurveyResultsAction() {
        training.setResultsShown(!(training.survey?.revealed ?? false)) {
            TrainingSessionDialogs.show($0, title: "The survey results did not change")
        }
    }

    /// "Are you sure?" as a submenu with one row, instead of a window.
    private func confirmation(_ title: String, _ action: Selector) -> NSMenu {
        let menu = NSMenu()
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func stopSessionAction() {
        training.endSession { TrainingSessionDialogs.show($0, title: "The session did not stop") }
    }

    @objc private func stopSurveyAction() {
        training.stopSurvey { TrainingSessionDialogs.show($0, title: "The AI survey did not stop") }
    }

    /// `GET /test/training?do=…`: the rows as they read now, after asking for an action (its
    /// result shows on the next call). No dialogs: `stop` does not ask.
    func testTraining(_ q: [String: String]) -> String {
        let log: (TrainingSessionControl.Failure?) -> Void = { overlayInfo("🎓 test: \($0?.text ?? "ok")") }
        switch q["do"] {
        case "refresh": refreshTrainingState()
        case "survey-start": training.startSurvey(then: log)
        case "survey-show": training.setResultsShown(q["on"] != "0", then: log)
        case "survey-stop": training.stopSurvey(then: log)
        case "session-stop": training.endSession(then: log)
        case "popup":   // the Start session submenu by itself, off the Retina, also during a session
            training.refreshFolders()
            let seconds = q["close"].flatMap(Double.init) ?? 4
            let screen = NSScreen.physical.first { !$0.localizedName.localizedCaseInsensitiveContains("built-in") } ?? NSScreen.main
            let at = NSPoint(x: (screen?.frame.midX ?? 0), y: (screen?.frame.maxY ?? 0) - 100)
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                guard let self, !self.isMenuOpen else { return }
                self.wsStatusItem.submenu = nil
                self.fillSessionSubmenu()
                let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.sessionSubmenu.cancelTracking() }
                RunLoop.main.add(timer, forMode: .common)
                self.sessionSubmenu.popUp(positioning: nil, at: at, in: nil)
                timer.invalidate()
                self.newSessionRow.reset()   // leave no test text in the row
                self.refreshWsItem()
            }
        case "unfold":   // the menu with Start session (or `row=survey` / `stop`) open, for `close` seconds
            openMenu(unfolding: q["row"] == "survey" ? surveyItem : q["row"] == "stop" ? stopSessionItem : wsStatusItem, closeAfter: q["close"].flatMap(Double.init) ?? 4)
        case "create": q["name"].map { training.create(name: $0, then: log) }
        case "resume": q["folder"].map { training.resume(folder: $0, then: log) }
        default: break
        }
        func titles(_ items: [NSMenuItem]) -> [String] {
            items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title)
        }
        let json: [String: Any] = [
            "rows": titles([wsStatusItem, surveyItem, stopSessionItem]),
            "survey": titles((surveyItem.submenu?.items ?? []).filter(\.isEnabled)),
            "session": titles(wsStatusItem.submenu?.items ?? []),
            "daemon": TrainingSessionControl.base,
            "typed": [newSessionRow.date.stringValue, newSessionRow.topic.stringValue],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The folders to resume, or the survey's state: ahead of time, and again on every open.
    private func refreshTrainingState() {
        if sessionActive { training.refreshSurvey() } else if wsConnected { training.refreshFolders() }
    }

    /// ▶︎ New workshop…, the folders to resume (today's first), and the host page.
    private func fillSessionSubmenu() {
        sessionSubmenu.removeAllItems()
        func row(_ title: String, _ action: Selector?, to menu: NSMenu, folder: String? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = folder
            menu.addItem(item)
        }
        func resume(_ f: TrainingSessionControl.Folder, to menu: NSMenu, today: Bool = false) {
            row((f.isTalk ? "🎙️ " : "👨‍🏫 ") + f.name + (today ? "  · TODAY" : ""),
                #selector(resumeSessionAction(_:)), to: menu, folder: f.name)
        }
        sessionSubmenu.addItem(newSessionItem)
        let list = TrainingSessionControl.resumeList(training.folders, day: TrainingSessionControl.today())
        if !training.folders.isEmpty {
            sessionSubmenu.addItem(.separator())
            list.today.forEach { resume($0, to: sessionSubmenu, today: true) }
            list.recent.forEach { resume($0, to: sessionSubmenu) }
        }
        if !list.older.isEmpty {
            let older = NSMenu()
            list.older.forEach { resume($0, to: older) }
            let item = NSMenuItem(title: "Older", action: nil, keyEquivalent: "")
            item.submenu = older
            sessionSubmenu.addItem(item)
        }
        sessionSubmenu.addItem(.separator())
        row("🌐 Host page ↗", #selector(openHostLandingAction), to: sessionSubmenu)
    }

    @objc private func startTrainingAssistantAction() {
        let script = """
        tell application "Terminal"
            set t to do script "cd ~/workspace/training-assistant && DAEMON_OPEN_BROWSER=0 ./start.sh"
            set custom title of t to "Training Assistant"
            set title displays custom title of t to true
            activate
        end tell
        """
        DispatchQueue.global().async { AppleScriptRunner.run(script) }
    }

    /// F8 / ⌘⌃C global hotkey lands here.
    @objc func openDreamPlainWorkspace() {
        openWorkspaceTerminal(command: "claude")
    }

    /// ⌘⌃Y global hotkey lands here — the ⌘⌃C window with the other agent in
    /// it. `copilot` is on the PATH via Homebrew, and the window's login shell
    /// finds it there the same way it finds `claude`.
    @objc func openCopilotWorkspace() {
        openWorkspaceTerminal(command: "copilot")
    }

    /// ⌘⌃X global hotkey lands here — the ⌘⌃C window with Codex CLI in it.
    /// Typed into an interactive shell, `codex` resolves to the `~/.zshrc`
    /// function, so the window gets its `--yolo` like one opened by hand.
    @objc func openCodexWorkspace() {
        openWorkspaceTerminal(command: "codex")
    }

    /// ⌘⌃T global hotkey lands here — same window, no `claude`: just a shell.
    /// The empty `do script ""` opens the window and runs NOTHING: ~/.zshrc
    /// already cds a shell that started in $HOME to ~/workspace, so an explicit
    /// `cd` would only print a redundant command line into a fresh window.
    @objc func openPlainTerminalWorkspace() {
        openWorkspaceTerminal(command: nil)
    }

    /// The screen a point is on — for the cursor, that is the screen Victor is
    /// looking at when he reaches for the shortcut, and the only one he can
    /// mean. (Pinning these windows to the built-in Retina, as this used to,
    /// puts them on the projector during a workshop.)
    ///
    /// It takes the point rather than sampling `NSEvent.mouseLocation` itself so
    /// that the screen and the quarter below are answered from **one** sample: two
    /// separate reads can straddle a screen or quadrant edge while the hand is
    /// still moving, and the window would then be sized for one screen and placed
    /// by the other half of a different one.
    private func screen(containing p: NSPoint) -> NSScreen {
        NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) })
            ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Which quarter of `screen` the cursor is in. The window opens **where the
    /// hand already is**: the shortcut is pressed while looking at a spot, and that
    /// spot is the answer to "where do you want this" — a fixed corner lands the
    /// terminal on top of what is being read about as often as not.
    ///
    /// NB `NSScreen` coordinates count y **upward**, so `p.y < midY` is the BOTTOM
    /// half (the opposite of every top-left-origin space in this file).
    private func quarter(of p: NSPoint, on screen: NSScreen) -> ScreenQuarter {
        let f = screen.frame
        switch (p.y < f.midY, p.x < f.midX) {
        case (true, true):   return .bottomLeft
        case (true, false):  return .bottomRight
        case (false, true):  return .topLeft
        case (false, false): return .topRight
        }
    }

    /// Open a Terminal window in ~/workspace on the screen under the cursor,
    /// optionally running `command`.
    ///
    /// **The command is typed into the window by `do script`.** It used to travel
    /// in a `/tmp/victor_*.sh` file passed as the shell's argv, which closed one
    /// real race — `do script` writes its characters into a window that already
    /// has keyboard focus, so anything typed in that gap interleaves and the shell
    /// runs `clahelloude` — but paid for it with a **whole extra zsh per window**:
    /// Terminal opens a document by running it from the window's own login shell,
    /// so the tree was `login → zsh --login → zsh -l victor_claude.sh → claude`
    /// instead of `login → zsh --login → claude`. The race is rare (it needs a
    /// keystroke inside the ~200 ms the window takes to appear) and self-evident
    /// when it happens; the extra process is permanent. So the simple shape is
    /// back, deliberately.
    ///
    /// A second consequence, this one in our favour: `do script` runs in an
    /// **interactive** login shell, so ~/.zshrc loads — which is what cds a window
    /// started in $HOME to ~/workspace (no explicit `cd` to print) and what makes
    /// aliases exist again.
    private func openWorkspaceTerminal(command: String?) {
        // `do script` / `open` already spawn a NEW window (not a tab), but
        // without an explicit `set bounds` Terminal reopens it on whichever
        // display it last had a window on. Both the screen AND the quarter come
        // from where the cursor was at the moment of the shortcut — one sample,
        // read once here and passed to both (see `screen(containing:)`). This
        // used to be pinned to `.bottomLeft`, which meant reaching for a terminal
        // while reading the bottom-left of a screen covered exactly what you were
        // looking at.
        let cursor = NSEvent.mouseLocation
        let screen = screen(containing: cursor)
        let displayID = displayID(of: screen)
        let (l, t, r, b) = appleScriptBounds(screen: screen, quarter: quarter(of: cursor, on: screen))

        // `do script` opens the window AND returns only once it exists, so the
        // bounds can be written on the next line — no `open -a Terminal` +
        // window-count polling loop, which is what the script-file version needed
        // because `open` is asynchronous and would otherwise resize the *previous*
        // window. An empty command (⌘⌃T) opens the window and runs nothing.
        let script = """
        tell application "Terminal"
            do script "\(Self.escapeForAppleScript(command ?? ""))"
            activate
            set bounds of front window to {\(l), \(t), \(r), \(b)}
        end tell
        """
        DispatchQueue.global().async {
            _ = AppleScriptRunner.run(script, timeout: 10)
            Self.tileAfterOpening(displayID: displayID)
        }
    }

    /// Both callers pass literals, but the command lands inside an AppleScript
    /// string literal, so a quote or a backslash in it would end that string early
    /// and turn the rest into (invalid) code rather than into arguments.
    private static func escapeForAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Tile the screen the new window landed on, so the window that was already
    /// there makes room instead of being covered. The wait is for Terminal: the
    /// `set bounds` above is still settling when the script returns, and reading
    /// a frame mid-move would tile the window from a position it has already left.
    /// Only that display is touched — see `TerminalTiler.tile(onDisplay:)`.
    private static func tileAfterOpening(displayID: CGDirectDisplayID?) {
        Thread.sleep(forTimeInterval: 0.6)
        TerminalTiler.tile(onDisplay: displayID)
    }

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private enum ScreenQuarter { case topLeft, topRight, bottomLeft, bottomRight }

    private func openDreamClaude(directory: String, sessionName: String, quarter: ScreenQuarter) {
        let screen = statusItem.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let (l, t, r, b) = appleScriptBounds(screen: screen, quarter: quarter)

        // Typed into the window rather than carried by a `/tmp/dream_*.sh` file,
        // for the reason spelled out in `openWorkspaceTerminal`: a document opened
        // through Terminal is run BY the window's shell, so the script file cost an
        // extra zsh process for the lifetime of every one of these windows.
        let command = "cd \(directory) && claude '/rename \(sessionName)'"
        let script = """
        tell application "Terminal"
            do script "\(Self.escapeForAppleScript(command))"
            activate
            set bounds of front window to {\(l), \(t), \(r), \(b)}
        end tell
        """
        DispatchQueue.global().async { AppleScriptRunner.run(script, timeout: 10) }
    }

    private func appleScriptBounds(screen: NSScreen, quarter: ScreenQuarter) -> (Int, Int, Int, Int) {
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens[0].frame.height
        let f = screen.visibleFrame
        let halfW = f.width / 2
        let halfH = f.height / 2
        let nsX: CGFloat
        let nsY: CGFloat
        switch quarter {
        case .topLeft:     nsX = f.minX;         nsY = f.minY + halfH
        case .topRight:    nsX = f.minX + halfW;  nsY = f.minY + halfH
        case .bottomLeft:  nsX = f.minX;         nsY = f.minY
        case .bottomRight: nsX = f.minX + halfW;  nsY = f.minY
        }
        let asLeft = Int(nsX)
        let asTop = Int(primaryHeight - nsY - halfH)
        let asRight = Int(nsX + halfW)
        let asBottom = Int(primaryHeight - nsY)
        return (asLeft, asTop, asRight, asBottom)
    }

    @objc private func quitApp() {
        overlayInfo("Quit")
        onQuit?()
        exit(0)
    }

    @objc private func breakAction(_ sender: NSMenuItem) {
        if let until = sender.representedObject as? Date { onBreakUntil?(until); return }
        guard let minutes = sender.representedObject as? Int else { return }
        onBreak?(minutes)
    }

    @objc private func stopwatchAction() {
        onStopwatch?()
    }

    @objc private func pickCountryAction(_ sender: NSMenuItem) {
        guard let tz = sender.representedObject as? String,
              let c = BreakCountry.all.first(where: { $0.tz == tz }) else { return }
        onPickCountry?(c)
    }

    private func killPort(_ port: Int) {
        onKillPort?(port)
    }

    // MARK: - Public API

    func updateWsStatus(_ connected: Bool) {
        wsConnected = connected
        refreshTrainingState()
        refreshWsItem()
        refreshMenuIcon()
    }

    func setJoinLinkEnabled(_ enabled: Bool) {
        sessionActive = enabled
        training.sessionSettled()
        refreshTrainingState()
        refreshWsItem()
        refreshMenuIcon()
    }

    private func refreshClipboardLinkItem() {
        let shown = isClipboardLinkShown?() ?? false
        let text = PasteboardGate.sync { $0.string(forType: .string) }?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isLink = !text.contains(where: \.isNewline)
            && ["http", "https"].contains(URL(string: text)?.scheme?.lowercased() ?? "")
        clipboardLinkItem.isHidden = !(isLink || shown)
        clipboardLinkItem.title = "🔗 Display clipboard link ⧈" + (shown ? "  ✓" : "")
    }

    private func refreshWsItem() {
        feedbackFormItem?.isHidden = !sessionActive
        let survey = sessionActive && wsConnected ? training.survey : nil
        stopSessionItem?.isHidden = !sessionActive
        surveyItem?.isHidden = survey == nil
        if let survey, surveyItem != nil {
            surveyItem.title = TrainingSessionControl.surveyTitle(survey)
            surveyStartItem.isEnabled = !survey.active
            surveyResultsItem.isEnabled = survey.active
            surveyResultsItem.title = "📊 Show results" + (survey.revealed ? "  ✓" : "")
            surveyStopItem.isEnabled = survey.active
            // Stopping deletes the answers: with any in, it takes a second click.
            surveyStopItem.submenu = survey.active && survey.answered > 0
                ? confirmation("Yes, stop and delete the answers", #selector(stopSurveyAction)) : nil
        }
        wsStatusItem.submenu = nil
        if sessionActive {
            let shown = isJoinLinkShown?() ?? false
            wsStatusItem.title = "🟢 Display Interact Link ⧈" + (shown ? "  ✓" : "")
            wsStatusItem.isEnabled = true
            wsStatusItem.action = #selector(displayJoinLinkAction)
            wsStatusItem.target = self
        } else if wsConnected {
            // 🟡 The daemon is up but no session is started: the row says what is missing
            // and holds the way out, start or resume (2026-12-16; it used to open the
            // host's landing page). Yellow, not ⚪, since 2026-11-27.
            wsStatusItem.action = nil
            if let starting = training.starting {
                wsStatusItem.title = "⏳ Starting \(starting)…"
                wsStatusItem.isEnabled = false
            } else {
                wsStatusItem.title = "🟡 Start session"
                wsStatusItem.isEnabled = true
                fillSessionSubmenu()
                wsStatusItem.submenu = sessionSubmenu
            }
        } else {
            wsStatusItem.title = "🟥 Start training assistant"
            wsStatusItem.isEnabled = true
            wsStatusItem.action = #selector(startTrainingAssistantAction)
            wsStatusItem.target = self
        }
    }

    func flashScreenshotIcon() {
        guard let button = statusItem.button else { return }
        button.image = nil
        button.title = "📷"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            button.title = ""
            self?.refreshMenuIcon()
        }
    }

    func setTranscribing(_ active: Bool) {
        isTranscribing = active
        updateTranscribeTitle()
        refreshMenuIcon()
    }

    func setTranscriptionStale(_ stale: Bool) {
        isTranscriptionStale = stale
        refreshMenuIcon()
    }

    func setTranscriptionPowerState(_ state: TranscriptionController.State) {
        powerState = state
        refreshMenuIcon()
        updateStopBlinkTimer()
        if transcribeItem != nil { updateTranscribeTitle() }
    }

    /// **The three rows at the top of the 🎙️ menu, the one in force ticked** (2026-11-25,
    /// Victor: *"pune de fapt 3 opțiuni: 🟢 Transcribing; 🟠 Recording audio; 🟥 stopped. cu
    /// bifa în față pe ce e acum activ. orice setez, la AC se resetează pe verde"*). Each row
    /// wears the colour the menu bar mic takes in that state (🟢 = its plain ink).
    /// 🟠 is one row for two states: listening (the last 10 min in memory, written out when
    /// voices are heard) and recording — he asked for the listener to be 🟠 too.
    enum TranscriptionMenu {
        typealias Choice = TranscriptionController.Choice
        typealias State = TranscriptionController.State

        static let rows: [(title: String, choice: Choice, hint: String)] = [
            ("🟢 Transcribing", .transcribe,
             "Whisper transcribes live. Plugging in the charger always comes back here."),
            ("🟠 Recording audio", .listen,
             "No Whisper: the mic is recorded to disk once voices are heard (the last 10 min are kept), "
             + "and transcribed when 🟢 Transcribing runs again. Unplugging the charger comes here."),
            ("🟥 Not listening", .off,
             "Nothing listens, nothing is recorded — for the plane whose noise would keep waking the recorder."),
        ]

        /// The row that gets the tick.
        static func ticked(_ state: State) -> Choice {
            switch state {
            case .transcribing: return .transcribe
            case .recording, .listening: return .listen
            case .stopped: return .off
            }
        }

        /// The menu bar item's tooltip: the state, in a few words.
        static func tooltip(_ state: State) -> String {
            switch state {
            case .transcribing: return "Transcribing live"
            case .recording: return "Recording for later transcribing"
            case .listening: return "Waiting for voices to record them for later transcribing"
            case .stopped: return "Stopped: not transcribing, not recording"
            }
        }
    }

    @objc private func transcriptionChoiceAction(_ sender: NSMenuItem) {
        let rows = TranscriptionMenu.rows
        guard rows.indices.contains(sender.tag) else { return }
        onTranscriptionChoice?(rows[sender.tag].choice)
    }

    private func refreshMenuIcon() {
        guard let button = statusItem.button else { return }
        // **The V alone** (2026-12-11, Victor: *"stop displaying any icons on top of the V
        // menu bar icon. They are disturbing and not understandable"*). The 🟢/🟡/🟥
        // training-assistant badge (2026-11-27) lives only in the menu's own row now, and
        // failing ⏰ jobs only in the ⏰ row and the V's tooltip.

        // **The V is the app; the microphone has its own item** (2026-11-19,
        // Victor: the menu icon becomes the V-in-a-circle logo, and *"another menu
        // bar item which represents the microphone which is currently selected, to
        // be constantly displayed"*). The 🟢/🟡/🟥 training-assistant badge and the
        // 🟥 memory plate stay on the V; everything about the microphone — which
        // one, and whether Whisper hears it — moved to `micStatusItem`.
        button.image = platedForMemoryPressure(makeLogoIcon(badge: nil))
        refreshMicItem()
        updateStopBlinkTimer()
        updateMemoryBlinkTimer()
    }

    // MARK: - 🎙️ The microphone item

    /// **Always the microphone, with the transcription state as a corner mark**
    /// — what the 💬 icon drew before the V took it (2026-11-19). The mic is the
    /// one Whisper is hearing while it runs, else the one picked in the menu,
    /// else the system default input mapped onto `MicRoster`; never blank, so
    /// the item never jumps in and out of the bar.
    private func refreshMicItem() {
        guard let micStatusItem else { return }
        let glyph = shownMicGlyph()
        // **Three power states, three pictures** (2026-11-20, Victor: *"normal (transcriu):
        // logo curat. b) pe baterie … un zig zag rosu peste logoul microfonului. c) un semn
        // de 'paused' (doua bare groase verticale verzi)"*). The 👂 and 🍃 corner emoji
        // they replace were too small to tell apart at a glance.
        let mark: String?
        var overlay = MicOverlay.none
        if isRecordingOnBattery || isListeningOnBattery { mark = nil; overlay = .recording }
        else if !isTranscribing && isTranscriptionPausedByBattery { mark = nil; overlay = .pause(lit: pauseBlinkLit) }
        else if !isTranscribing { mark = stopBlinkAlt ? "🟦" : "🟥" }
        else if isTranscriptionStale { mark = nil; overlay = .idle(lit: idleBlinkLit) }
        else { mark = nil }
        updatePauseBlink(overlay)
        updateIdleBlink(overlay)
        micStatusItem.setImage(makeMicIcon(glyph, badge: mark, overlay: overlay)
                               ?? makeEmojiIcon(glyph, badge: mark, overlay: overlay)
                               ?? makeMicIcon("🎙️", badge: mark, overlay: overlay))
        let mic = MicRoster.byGlyph(glyph)
        let name = mic.map { "\($0.glyph) \($0.label)" } ?? glyph.nonBlank(or: "unknown input")
        // Short: the state first (2026-11-25, Victor: *"tooltip … să zică scurt care e
        // starea"*), then the microphone.
        let state = powerState == .transcribing && !isTranscribing ? "Transcription down, restarting"
            : powerState == .transcribing && isTranscriptionStale ? "Transcribing, no words for a while"
            : TranscriptionMenu.tooltip(powerState)
        micStatusItem.setToolTip("\(state) · \(name)")
    }

    /// The 🟥 pause mark blinks **slowly** (2026-11-25): 1.2 s lit, 1.2 s dark — slower
    /// than anything else in the bar, because it means "resting", not "look at me".
    private func updatePauseBlink(_ overlay: MicOverlay) {
        guard case .pause = overlay else {
            pauseBlinkTimer?.invalidate(); pauseBlinkTimer = nil; pauseBlinkLit = true
            return
        }
        guard pauseBlinkTimer == nil else { return }
        let timer = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.pauseBlinkLit.toggle()
            self.refreshMicItem()
        }
        RunLoop.main.add(timer, forMode: .common)
        pauseBlinkTimer = timer
    }

    /// The stale mic blinks **slower still** (2026-12-05): 2 s in the bar's ink, 2 s grey —
    /// "nobody is talking" should only stir, never call for attention.
    private func updateIdleBlink(_ overlay: MicOverlay) {
        guard case .idle = overlay else {
            idleBlinkTimer?.invalidate(); idleBlinkTimer = nil; idleBlinkLit = true
            return
        }
        guard idleBlinkTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.idleBlinkLit.toggle()
            self.refreshMicItem()
        }
        RunLoop.main.add(timer, forMode: .common)
        idleBlinkTimer = timer
    }

    private func shownMicGlyph() -> String {
        if isTranscribing, !transcribeSource.isEmpty { return transcribeSource }
        if let mic = MicRoster.byId(chosenMic) { return mic.glyph }
        if let name = LiveCaptionsStream.defaultInputName(),
           let mic = MicRoster.all.first(where: { name.range(of: $0.pattern, options: .caseInsensitive) != nil }) {
            return mic.glyph
        }
        return transcribeSource.isEmpty ? "🎙️" : transcribeSource
    }

    /// 🔋 The row about the audio recorded off the charger. Kept while the menu is open, so
    /// the count moves under his eyes; absent when there is nothing to say.
    func updateBacklog(_ change: (inout BacklogStatus) -> Void) {
        change(&backlog)
        if let title = backlogTitle() { backlogItem?.title = title }
    }

    private func backlogTitle() -> String? {
        backlog.title(waiting: powerState == .transcribing ? onBacklogWaiting?() : nil)
    }

    /// The mic item's menu (2026-11-20): every row that acts on the voice —
    /// 🎙️ Transcribing ▸, 💬 summary, 🎬 Live Captions, ⏺️ Record
    /// voice — then, under a line, the mic pick (Automatic + the roster). Built
    /// fresh on open; `removeAllItems` in `MicStatusItem` frees the rows first.
    private func fillMicMenu(_ menu: NSMenu) {
        guard transcribeItem != nil else { return }
        updateTranscribeTitle()
        updateTailItem()
        refreshVoiceRecordItem()
        onMenuTick?()   // the 🎬 row's minutes and dollars
        // 🟢/🟠/🟥 The three choices, the one in force ticked, aligned with every other row.
        let ticked = TranscriptionMenu.ticked(powerState)
        for (index, row) in TranscriptionMenu.rows.enumerated() {
            var title = row.title
            // The DJI's transmitter battery rides on 🟢 while it is the one transcribed
            // (`🟢 Transcribing · 🎤 DJI 80 %`), as it did on the old Transcribing row.
            if row.choice == .transcribe, powerState == .transcribing, isTranscribing,
               let mic = MicRoster.byGlyph(transcribeSource), mic.id == "rx",
               let dji = djiMenuSuffix?() {
                title += " · \(mic.glyph) \(mic.short) \(dji)"
            }
            let item = NSMenuItem(title: title, action: #selector(transcriptionChoiceAction(_:)), keyEquivalent: "")
            item.target = self
            // A tag, not a `representedObject`: the mic-pick rows are found by
            // `representedObject is String`, and a choice string would join them.
            item.tag = index
            item.state = row.choice == ticked ? .on : .off
            item.toolTip = row.hint
            DjiLogo.apply(title, to: item)   // `· 🎤 DJI` → the DJI wordmark, as in the mic rows
            menu.addItem(item)
        }
        if let title = backlogTitle() {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = "Audio recorded while 🟠, turned into text in the day's transcript"
            menu.addItem(item)
            backlogItem = item
        }
        menu.addItem(.separator())
        menu.addItem(tailItem)
        for item in [summaryItem, liveCaptionsItem, voiceRecordItem] {
            if let item { menu.addItem(item) }
        }
        menu.addItem(.separator())
        appendMicRows(to: menu)
        menu.addItem(.separator())
        let victorMic = NSMenuItem(title: "", action: #selector(toggleVictorMic), keyEquivalent: "")
        victorMic.target = self
        applyVictorMicRow(victorMic)
        menu.addItem(victorMic)
        // The cached state is up to 5 s old; repaint the row once a fresh one lands.
        VictorMicLink.shared.refresh { [weak self, weak victorMic] in
            if let victorMic { self?.applyVictorMicRow(victorMic) }
        }
    }

    /// 🪄 Victor Noiseless — the noise-cancelled microphone run by the victor-mic app
    /// (`VictorMicLink`). Ticked = cleaning; a click flips to the raw microphone and back.
    private func applyVictorMicRow(_ item: NSMenuItem) {
        let row = VictorMicLink.row(VictorMicLink.shared.state) { name in
            MicRoster.all.first { name.range(of: $0.pattern, options: .caseInsensitive) != nil }?.glyph
        }
        item.title = row.title
        item.isEnabled = row.enabled
        item.state = row.ticked ? .on : .off
    }

    @objc private func toggleVictorMic() {
        let on = !(VictorMicLink.shared.state?.clean ?? true)
        VictorMicLink.shared.setClean(on)
    }

    /// The V-in-a-circle logo (Flaticon "Letter V", 2026-11-19) in the bar's ink,
    /// with the badge — baked like `makeMicIcon`, since the colour badge rules out
    /// a template image.
    private func makeLogoIcon(badge: String?) -> NSImage? {
        guard let url = Bundle.module.url(forResource: "icon_v", withExtension: "png"),
              let logo = NSImage(contentsOf: url) else { return makePngIcon("icon_chat", badge: badge) }
        let dark = statusItem?.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .aqua
        let size = NSSize(width: 18, height: 18)
        let inked = NSImage(size: size, flipped: false) { rect in
            let box = rect.insetBy(dx: 1, dy: 1)
            logo.draw(in: box)
            (dark ? NSColor.white : NSColor.black).set()
            box.fill(using: .sourceAtop)
            return true
        }
        let composite = NSImage(size: size)
        composite.lockFocus()
        inked.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver,
                   fraction: MenuBarInk.strength)
        if let badge, !badge.isEmpty { drawBadge(badge, canvas: size) }
        composite.unlockFocus()
        composite.isTemplate = false
        return composite
    }

    // MARK: - 🟥 Memory pressure plate

    /// Raise or drop the red plate. `detail` is the one-line "why" for the menu
    /// row; the plate itself carries no text — 18 points of menu bar cannot hold
    /// a number anybody can read.
    func setMemoryPressure(_ hurting: Bool, detail: String) {
        memoryPressureItem?.title = detail
        memoryPressureItem?.isHidden = !hurting
        guard hurting != isMemoryHurting else { return }
        isMemoryHurting = hurting
        // Always come back on the lit phase, so switching on is visible
        // immediately instead of up to a beat later.
        memoryBlinkOn = hurting
        refreshMenuIcon()
    }

    /// The icon, on a red rounded plate, on the lit half of the blink.
    ///
    /// The plate is composited into the image rather than set as a layer
    /// background on the status button: `NSStatusBarButton` redraws itself on
    /// every appearance change, menu open and menu bar relayout, and each of
    /// those quietly drops a `layer.backgroundColor` set from outside. A baked
    /// bitmap is the only thing here that survives all three — the same reason
    /// every other badge in this file is drawn rather than attached.
    private func platedForMemoryPressure(_ image: NSImage?) -> NSImage? {
        guard let image, isMemoryHurting, memoryBlinkOn else { return image }
        let size = image.size
        let plated = NSImage(size: size)
        plated.lockFocus()
        // Not pure red: at full saturation the plate wins over the icon sitting
        // on it, and the icon is what says *which* app is shouting.
        NSColor(calibratedRed: 0.85, green: 0.12, blue: 0.12, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size),
                     xRadius: 4, yRadius: 4).fill()
        image.draw(in: NSRect(origin: .zero, size: size))
        plated.unlockFocus()
        plated.isTemplate = false
        return plated
    }

    private func updateMemoryBlinkTimer() {
        guard isMemoryHurting else {
            memoryBlinkTimer?.invalidate()
            memoryBlinkTimer = nil
            memoryBlinkOn = false
            return
        }
        guard memoryBlinkTimer == nil else { return }
        // 0.9 s — deliberately faster than the 2 s transcription blink. That one
        // means "something is off"; this one means "the machine is choking right
        // now", and the eye reads the quicker pulse as the more urgent of the
        // two when both happen to be running.
        let timer = Timer(timeInterval: 0.9, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.memoryBlinkOn.toggle()
            self.refreshMenuIcon()
        }
        RunLoop.main.add(timer, forMode: .common)
        memoryBlinkTimer = timer
    }

    /// The red row is clickable, and Activity Monitor's Memory tab is the one
    /// place that answers the next question — *which* process.
    @objc private func openActivityMonitorAction() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    private func updateStopBlinkTimer() {
        // "Stopped" here means on AC but Whisper isn't running — an error
        // state in the auto-on model (it should always run on AC). Blink the
        // red stop icon to flag it, at any hour. On battery we show the leaf
        // instead, so this never fires there.
        let isStopped = !isTranscribing && powerState == .transcribing
        if isStopped {
            if stopBlinkTimer == nil {
                let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                    guard let self = self else { return }
                    self.stopBlinkAlt.toggle()
                    self.refreshMenuIcon()
                }
                RunLoop.main.add(timer, forMode: .common)
                stopBlinkTimer = timer
            }
        } else {
            stopBlinkTimer?.invalidate()
            stopBlinkTimer = nil
            stopBlinkAlt = false
        }
    }

    /// Resource PNG composited with a badge in the bottom-right quadrant.
    private func makePngIcon(_ resourceName: String, badge: String?) -> NSImage? {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "png"),
              let base = NSImage(contentsOf: url) else { return nil }
        let size = NSSize(width: 18, height: 18)
        let composite = NSImage(size: size)
        composite.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size))
        if let badge = badge, !badge.isEmpty {
            drawBadge(badge, canvas: size)
        }
        composite.unlockFocus()
        composite.isTemplate = false
        return composite
    }

    /// Render any emoji as a colored 18×18 menu-bar icon, optionally with a small
    /// emoji badge in the bottom-right 9×9 quadrant (50% w × 50% h).
    /// `isTemplate = false` is essential — template images are forced to a single
    /// tone by macOS, which strips the emoji's color glyph (renders as a white blob).
    /// Apple Color Emoji draws colored only when the host image is non-template.
    private func makeEmojiIcon(_ emoji: String, badge: String? = nil, overlay: MicOverlay = .none) -> NSImage? {
        guard !emoji.isEmpty else { return nil }
        let size = NSSize(width: 18, height: 18)
        let composite = NSImage(size: MicOverlay.canvas(overlay))
        composite.lockFocus()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16)]
        let str = emoji as NSString
        let strSize = str.size(withAttributes: attrs)
        let origin = NSPoint(x: (size.width - strSize.width) / 2,
                             y: (size.height - strSize.height) / 2)
        let cg = NSGraphicsContext.current?.cgContext
        cg?.setAlpha(MicOverlay.opacity(overlay))
        cg?.beginTransparencyLayer(auxiliaryInfo: nil)
        str.draw(at: origin, withAttributes: attrs)
        if MicOverlay.tints(overlay) {
            // A colour emoji cannot take the state's colour any other way: flatten it.
            MicOverlay.ink(overlay, dark: isBarDark).set()
            NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        }
        cg?.endTransparencyLayer()
        cg?.setAlpha(1)
        if let badge = badge, !badge.isEmpty {
            drawBadge(badge, canvas: size)
        }
        composite.unlockFocus()
        composite.isTemplate = false
        return composite
    }

    private var isBarDark: Bool {
        statusItem?.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) != .aqua
    }

    /// **The microphone as a line drawing in the menu bar's ink** (2026-11-13,
    /// Victor: *"the microphone symbol should be black and white sketched, just
    /// like Walkie Talkie is … the red dot or the square red still is there, but
    /// otherwise the icon is white, not full color"*). An SF Symbol per roster
    /// microphone, drawn white on a dark bar and black on a light one; the badge
    /// stays a colour emoji, which is why this cannot be a template image — the
    /// ink is baked, and `appearanceObservation` re-bakes it when the bar flips.
    /// The menu's rows keep the colour emoji (`MicRoster.glyph`, shared with
    /// Walkie Talkie's menu). A glyph with no symbol here → nil, and the caller
    /// falls back to the emoji. Reverses 2026-09-28 (the colour 💻 back).
    static let micSymbols: [String: String] = [
        "xlr": "mic", "rx": "music.mic", "stage": "building.columns",
        "bose": "headphones", "mac": "laptopcomputer", "👂": "ear",
    ]

    private func makeMicIcon(_ glyph: String, badge: String? = nil, overlay: MicOverlay = .none) -> NSImage? {
        let id = MicRoster.byGlyph(glyph)?.id ?? glyph
        guard let name = Self.micSymbols[id] else { return nil }
        let dark = isBarDark
        // **Monochrome, inked by hand** (2026-11-25, Victor on the laptop: *"nu e citibil"*):
        // a one-colour palette also paints a symbol's fill layer, so `laptopcomputer` came out
        // a solid white slab. Monochrome draws only the outline; `sourceAtop` gives it the ink.
        // The laptop is wide and short, so it gets a bigger, heavier glyph and up to 22 pt.
        // **The laptop is Victor's own drawing** (2026-11-25): `mic_laptop.png`, an alpha mask
        // (black line art → opaque) inked like the symbols; the SF `laptopcomputer` stays
        // only as a fallback if the resource is missing.
        // **The DJI is DJI's own wordmark** (2026-12-07, Victor: *"în loc de acest microfon
        // … exact label-ul de aici, de DJI"*): the `mic_dji.png` mask the menu's rows already
        // draw (`DjiLogo`), inked here like the laptop; `music.mic` stays only as a fallback.
        let wide = id == "mac"
        let config = NSImage.SymbolConfiguration(pointSize: wide ? 16 : 14, weight: wide ? .medium : .regular)
            .applying(.preferringMonochrome())
        let customMask: (name: String, height: CGFloat)? = wide ? ("mic_laptop", 18)
            : id == "rx" ? ("mic_dji", 13) : nil
        let custom: NSImage? = customMask.flatMap { mask in
            Bundle.module.url(forResource: mask.name, withExtension: "png").flatMap { url in
                NSImage(contentsOf: url).map { img in
                    img.size = NSSize(width: mask.height * img.size.width / img.size.height, height: mask.height)
                    return img
                }
            }
        }
        guard let raw = custom ?? NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        // 🟠 / blinking 🟥: the state is the mic's own colour (`MicOverlay`).
        let ink = MicOverlay.ink(overlay, dark: dark)
        let symbol = NSImage(size: raw.size, flipped: false) { r in
            raw.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true
        }
        let fit = min(1, 22 / symbol.size.width, 17 / symbol.size.height)
        let drawn = NSSize(width: symbol.size.width * fit, height: symbol.size.height * fit)
        let micWidth = max(MicOverlay.micSide, ceil(drawn.width) + 1)
        let size = NSSize(width: micWidth, height: 18)
        let composite = NSImage(size: MicOverlay.canvas(overlay, micWidth: micWidth))
        composite.lockFocus()
        // The grey half of `idle` is the same ink, see-through (`MicOverlay.idleOpacity`).
        symbol.draw(in: NSRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                               width: drawn.width, height: drawn.height),
                    from: .zero, operation: .sourceOver,
                    fraction: MicOverlay.opacity(overlay) * (MicOverlay.tints(overlay) ? 1 : MenuBarInk.strength))
        if let badge = badge, !badge.isEmpty {
            drawBadge(badge, canvas: size)
        }
        composite.unlockFocus()
        composite.isTemplate = false
        return composite
    }

    /// Chat-bubble PNG fallback (used briefly while transcribing before a source
    /// is detected). Always composites with badge so the indicator is visible.
    private func makeChatBubbleIcon(badge: String?) -> NSImage? {
        guard let url = Bundle.module.url(forResource: "icon_leaf", withExtension: "png"),
              let base = NSImage(contentsOf: url) else { return nil }
        let size = NSSize(width: 18, height: 18)
        let composite = NSImage(size: size)
        composite.lockFocus()
        base.draw(in: NSRect(origin: .zero, size: size))
        if let badge = badge, !badge.isEmpty {
            drawBadge(badge, canvas: size)
        }
        composite.unlockFocus()
        composite.isTemplate = false
        return composite
    }

    /// Draw an emoji badge centered in the bottom-right quadrant of the current
    /// drawing context. Caller owns lockFocus/unlockFocus.
    private func drawBadge(_ emoji: String, canvas: NSSize) {
        let quadSide = canvas.width / 2
        let quad = NSRect(x: canvas.width - quadSide, y: 0, width: quadSide, height: quadSide)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8)]
        let str = emoji as NSString
        let strSize = str.size(withAttributes: attrs)
        let origin = NSPoint(x: quad.midX - strSize.width / 2,
                             y: quad.midY - strSize.height / 2)
        str.draw(at: origin, withAttributes: attrs)
    }

    func setTranscribeSource(_ emoji: String) {
        transcribeSource = emoji
        updateTranscribeTitle()
        refreshMenuIcon()
    }

    private func updateTranscribeTitle() {
        // `setChosenMic` runs from `adoptMicChoice()` during launch, BEFORE
        // `setup()` has built the menu; with any pick but `auto` in the shared
        // file that dereferenced a nil row and crashed the app at every start
        // (found 2026-09-26 with `rx` picked). `setup()` is followed by
        // `setTranscribing(false)`, which renders the row once it exists.
        guard transcribeItem != nil else { return }
        // Read-only status row. Transcription runs automatically on AC and
        // pauses on battery — there is no manual start/stop, and since
        // 2026-11-20 no submenu either: 🐕 Tail and the 🔋 switch sit right
        // under it in the 🎙️ menu.

        // Reset everything; configure per-state below.
        transcribeItem.image = nil
        transcribeItem.submenu = nil
        transcribeItem.action = nil
        transcribeItem.target = self
        transcribeItem.keyEquivalent = ""
        transcribeItem.keyEquivalentModifierMask = []

        // Enabled with no action: the 🎙️ menu has `autoenablesItems = false`, so
        // the row reads in full ink instead of greyed out.
        transcribeItem.isEnabled = true

        // Not in the 🎙️ menu since 2026-11-25 (the 🟢/🟠/🟥 rows say it); the title is
        // still read by the debug endpoint.
        if powerState != .transcribing {
            DjiLogo.apply(TranscriptionMenu.tooltip(powerState), to: transcribeItem)
            return
        }

        if isTranscribing {
            // **The device's short name rides on the parent row** (2026-09-22),
            // which is Walkie Talkie's `Mic: 📡 DJI BT` applied here: the row is
            // read out of the corner of the eye with the menu open over his
            // work, and a bare picture is not a name — 🎤 and 📡 are the same
            // lavalier with and without its receiver, and telling them apart is
            // the whole reason the second one was added. The glyph stays in the
            // image so the row keeps the colour emoji this menu draws
            // everywhere else.
            // **🎙️ leads, the device follows in words** (2026-09-23, Victor:
            // *"microfonul merge la Transcribing"*) — `🎙️ Transcribing: 💻 Mac`,
            // the shape of Walkie Talkie's `Mic: 💻 Mac`. The 🎙️ came off
            // `Last 1m summary`, which is 💬 now.
            let mic = MicRoster.byGlyph(transcribeSource)
            // The DJI's transmitter battery rides after its name (2026-09-26,
            // `🎙️ Transcribing: 🎤 DJI 80 %`, or `— no TX`), only while the
            // receiver's USB status is live; other microphones get nothing.
            let dji = mic?.id == "rx" ? djiMenuSuffix?().map { " \($0)" } ?? "" : ""
            DjiLogo.apply("🎙️ Transcribing" + (mic.map { ": \($0.glyph) \($0.short)" } ?? "") + dji,
                          to: transcribeItem)
            transcribeItem.image = nil
        } else {
            // On AC but momentarily down (starting up, or a crash before the
            // heartbeat restart). Auto-recovers; nothing for the user to do.
            DjiLogo.apply("🎙️ Transcribing (off)", to: transcribeItem)
        }
    }

    /// Auto + one row per roster mic, ticked by what was picked — the lower
    /// half of the 🎙️ mic item's menu. **Auto first, and it spells the
    /// ladder out** (`Auto: 🎙️ > 🎤 > …`), the same row in the same words as Walkie
    /// Talkie's mic menu: the list he reads *is* the preference. No line between it
    /// and the mics since 2026-11-25 (Victor: *"să nu fie separat cu linie de surse"*).
    private func appendMicRows(to menu: NSMenu) {
        let auto = NSMenuItem(title: "Auto: \(MicRoster.ladder)",
                              action: #selector(pickSource(_:)), keyEquivalent: "")
        DjiLogo.apply(auto.title, to: auto)   // the 🎤 in the ladder is drawn as DJI's logo
        auto.target = self
        auto.representedObject = MicPreference.automatic
        auto.state = (chosenMic == MicPreference.automatic) ? .on : .off
        menu.addItem(auto)

        for mic in MicRoster.all {
            // Same glyphs as Walkie Talkie's `Mic` submenu, row for row
            // (2026-09-23, Victor: *"pune aceleași emoji ca-n walkie … toate
            // itemii să fie identici"*).
            let here = availableSources.contains(mic.glyph)
            // **Grey alone says it is absent** (2026-11-21, Victor: *"e evident că e not
            // connected, că e gri … zi doar DJI"*) — the ` — not connected` tail is gone,
            // here and in Walkie Talkie's `Mic` list.
            let item = NSMenuItem(title: "\(mic.glyph) \(mic.label)",
                                  action: #selector(pickSource(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = mic.id
            item.isEnabled = here
            DjiLogo.apply(item.title, to: item)   // after isEnabled: greys the logo too
            // **The tick follows what he asked for, not what is recording.**
            // The parent row above says which device is actually open, and a
            // pick whose device has been unplugged falls back to automatic — so
            // the two together read as *you asked for the receiver, you are on
            // the built-in*, which is the sentence he needs when a cable has
            // come out.
            item.state = (mic.id == chosenMic) ? .on : .off
            menu.addItem(item)
        }
    }

    @objc private func pickSource(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, id != chosenMic else { return }
        onPickSource?(id)
    }

    /// **What he picked** — `auto` or one of `MicRoster.ids`. Pushed in by
    /// `AppDelegate` rather than set from the click, so the tick can only ever
    /// show what is actually on disk: the click publishes the id to the file
    /// both apps share (`MicPreference`) and the tick follows the file coming
    /// back, which is also the path a pick made in Walkie Talkie's menu takes.
    func setChosenMic(_ id: String) {
        guard chosenMic != id else { return }
        chosenMic = id
        updateTranscribeTitle()
    }

    private func updateFluxInboxItem() {
        guard let item = fluxInboxItem else { return }
        let status = onTaskInboxStatus?() ?? (lastCheck: nil, launches: 0)
        item.title = FluxInboxMenu.title(lastCheck: status.lastCheck, launches: status.launches)
    }

    @objc private func checkTaskInboxAction() {
        // The poll is async; show that the click landed rather than leaving the
        // title reading "17m ago" until the round trip returns.
        fluxInboxItem?.title = "\(FluxInboxMenu.base) (checking…)"
        onCheckTaskInbox?()
    }

    private func updateTailItem() {
        let preview = onTailPreview?() ?? nil
        if let preview = preview, !preview.isEmpty {
            tailItem.title = "🐕 Tail \(preview)"
        } else {
            tailItem.title = "🐕 Tail"
        }
    }

    private func loadResourceIcon(_ name: String, size: NSSize = NSSize(width: 16, height: 16)) -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = size
        return img
    }

    private func emojiAsIcon(_ emoji: String, size: NSSize = NSSize(width: 16, height: 16)) -> NSImage? {
        guard !emoji.isEmpty else { return nil }
        let img = NSImage(size: size)
        img.lockFocus()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size.height - 2)]
        let str = emoji as NSString
        let strSize = str.size(withAttributes: attrs)
        let origin = NSPoint(x: (size.width - strSize.width) / 2,
                             y: (size.height - strSize.height) / 2)
        str.draw(at: origin, withAttributes: attrs)
        img.unlockFocus()
        return img
    }

    func setAvailableSources(_ sources: [String]) {
        availableSources = sources
        updateTranscribeTitle()
    }

    func transcriptionDebugState() -> TranscriptionDebugState {
        let iconMode: String
        if !isTranscribing {
            iconMode = "off"
        } else if isTranscriptionStale {
            iconMode = "stale"
        } else {
            iconMode = "on"
        }
        let micMenu = NSMenu()
        appendMicRows(to: micMenu)
        let micRows: [[String: Any]] = micMenu.items
            .filter { !$0.isSeparatorItem && $0.representedObject is String }
            .map { ["title": DjiLogo.plainTitle($0),
                    "enabled": $0.isEnabled,
                    "ticked": $0.state == .on] }
        return TranscriptionDebugState(
            isTranscribing: isTranscribing,
            isStale: isTranscriptionStale,
            isPausedByBattery: isTranscriptionPausedByBattery,
            source: transcribeSource,
            menuTitle: DjiLogo.plainTitle(transcribeItem),
            iconMode: iconMode,
            chosenMic: chosenMic,
            micRows: micRows,
            backlogRow: backlogTitle() ?? ""
        )
    }

    // MARK: - Port History Persistence

    private func loadPortHistory() {
        portHistory = PortKiller.loadHistory(from: portHistoryURL)
    }
}

enum VoiceRecordMenu {
    static let start = "⏺️ Record voice snippet"
    static let stop = "⏹️ Stop recording"
}
