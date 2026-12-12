# 🔍 Victor Search (⌘⌃3)

One box that finds **apps**, his **notes** in VS Code and the **slides** of every training deck — it replaces Spotlight, which Victor used only to launch apps. `VictorSearchPanel` (window), `VictorSearch.swift` (everything with no window in it: app matcher and ranker, layout, arrows, engine lifecycle decisions), `SlideSearch.swift` (the engine's answers, deck identity), `SlideNavigator` (open a deck at a slide), `SlideEngine` (the child process), `NotesSearch` (the VS Code notes window).

- **History.** The slide half was built on 2026-12-12 inside powerpoint-addons' font bar (a Carbon hotkey in that resident helper) and moved here the same day — *„hai să o mutăm în victor-mac"* — where it became Victor Search. The font bar keeps a 🔍 button that asks this app (`GET /victor-search?from=button`).
- **The keys: ⌘Space and ⌘⌃3**, both in `EventTapManager`, both a toggle of the same panel (swallowed; **autorepeat swallowed and ignored**: a held key would flicker the panel). ⌘Space is Spotlight's key, taken on 2026-12-12 — see *⌘Space replaces Spotlight* below. ⌘⌃3 is on the ⌘⌃ sheet as `search` 🔍; ⌘Space is on no sheet (there is no ⌘-only sheet, and it is the one key nobody has to look up). No menu row: the keys and a button are enough (`menu-bar.md`).
- **Opening.** On the screen under the mouse (`NSScreen.physical`, never the 🪞 screen), centred, the field 22% down, growing downwards with its top edge fixed, to 24 pt above the screen's bottom (then it scrolls). A **non-activating panel**: it takes the keyboard, the app in front stays in front. ⌘⌃3 again, Esc, or a click elsewhere (losing the keyboard) closes it. ⌘V/⌘C/⌘X/⌘A/⌘Z are routed by hand (`KeyPanel.performKeyEquivalent`): this app has no Edit menu, and a dictation arrives as a synthetic ⌘V.

## Apps

- **The index is a directory scan, never Spotlight's index** (`AppIndex.scan`): `/Applications`, `/Applications/Utilities`, `/System/Applications` (+ `Utilities`), `~/Applications`, `/System/Library/CoreServices/Applications`, each one folder deep (`/Applications/Some Suite/X.app`). Cached in memory, rescanned off the main thread at every open; the very first open scans inline (a few directory listings).
- **Matching from the first character** (`AppMatcher.match`, case/diacritic-insensitive), best first: `namePrefix` ("mic" → Microsoft PowerPoint) · `wordPrefix` ("pow", "code" → Visual Studio Code; a CamelCase part is a word, so "point" too) · `initials` ("vsc"; CamelCase parts count: "iji") · `contains` · then the guesses, **from four characters and only on a word starting with the same letter**: `typo` (Damerau–Levenshtein ≤ 1 against the start of the word: "chrmoe", "crome") · `subsequence` inside one word, at least two fifths of it typed ("pwpt"). Three-letter guesses were tried first and found half the Applications folder ("pow" → Pokémon).
- **Ranking** (`AppRanker.rank`, 5 rows): sure matches (up to `contains`) before guesses, and guesses only when fewer than 3 sure ones. Inside a group: **launch habit first** (`AppUsage.score`: launch count halving every 30 days since the last launch), then the match kind, the shorter name, the alphabet. So "chr" is Chrome Remote Desktop on day one and Google Chrome after one launch. Launches are remembered in `~/.victor-addons/victor-search-usage.json` (only those made from this panel).
- **Return / click** opens or activates it with `NSWorkspace.openApplication` and closes the panel. Apps are ranked synchronously on each keystroke: "chr" + Return does not wait for anything, whatever the slide engine is doing.

## Slides

- From **two characters**, 150 ms after the last key, `GET http://127.0.0.1:55131/search?q=…&k=12` (`SLIDE_SEARCH_URL` overrides the base). Only the latest query's answer is shown. Three thumbnails per row (192×108), in tiers by the engine's `grade`: `●●● Strong`, `●●○ Maybe`, `●○○ Long shot` (drawn at 70%); an empty tier is left out. Along each thumbnail's bottom a bar as long as `match` (0–1). Without those fields both are cut from `score` (≥ 0.45 → 3, ≥ 0.3 → 2). Under each: `Deck name #n`, a crossed eye when the slide is hidden. Thumbnails are decoded off the main thread and cached.
- **Layout** (`SearchLayout`): sections in this order, each only when it has something — **Apps, Notes (5 rows at most), Slides** — with **a thin divider between two that both exist**. Nothing above the slides → the grid starts right under the field.
- **Arrows**: ↑/↓ walk the app rows, the note rows, then the grid's rows (the next tier's when a tier ends); ←/→ move among slides in reading order and on a row stay with the text. **Preselected**: the best app when the query is a prefix match (name, word, initials), else the first note, else the first slide, else whatever there is. Once he moves the selection himself, later answers do not move it back (`userMoved`).
- **Picking a slide** (`SlideNavigator.goTo`): the deck opens in PowerPoint at that slide, normal view, hidden slides too, never a slide show; PowerPoint comes to the front. The quirks, each one measured: a deck already open is matched by **file identity** not path (Google Drive is both `~/My Drive` and `~/Library/CloudStorage/…`) and raised by opening it again under PowerPoint's own path (`set index of window` is accepted and ignored); opened through **LaunchServices** (AppleScript's `open` makes sandboxed PowerPoint ask for file access); `first presentation whose full name is …` answers the wrong deck, so the script loops over document windows; `go to slide (view of document window i) number N` once the deck shows up (polled every 0.3 s, 60 s at most); a slide past the end lands on the last one. AppleScript runs through `AppleScriptRunner` (osascript) under the **same Automation › Microsoft PowerPoint grant** 💾 `PowerPointDeck` (auto-save) already has — no new prompt.

## Notes (VS Code)

*„⌘Space, ⌘2 → caut în notițe; să mă duc acolo când dau search"* (2026-12-12). Victor's text notes are tabs of the **folder-less VS Code window**: ~150 of them, many unsaved `Untitled-NNN`, plus session notes under `###sesiuni/` in Drive. Only that window's extension host can read them, so `NotesSearch` asks the `victor-vsc` extension (`note-search.js` there; same matching rules as its title-bar box: all words, accents and case ignored, a half-typed last word matches).

- **Which window.** Each VS Code window runs its own extension host with its own listener on a random loopback port, published with a token in `~/.walkie-talkie/ide/vscode-<pid>.json` (the registry `VSCodeNotesBridge` and Walkie Talkie use). Every listener is asked in parallel (`GET /note-search?q=…&k=…`, header `x-relay-token`, 0.8 s); **only the folder-less window answers with rows**, a project window says `notes: false` without reading anything. Several notes windows → their rows are dealt in turn (`NotesSearch.merge`).
- **From two characters, with the slides**, 150 ms after the last key, in parallel with them; stale answers dropped by the same generation counter.
- **Rows** in Spotlight's two-line shape: a note glyph (yellow for a session note, a `+` badge for an unsaved one), the matching line with the typed words in bold, under it `note:line` plus `session` / `unsaved` / `recent` (a recent note file that is not an open tab). An untitled tab is named by its first line, as VS Code labels it.
- **Return / click** → `POST /note-reveal {uri, line}` **to the listener the row came from** (an `untitled:` tab exists only in its own window): that tab to the front, the caret on that line, centred, the window raised; then that VS Code instance is activated (by the pid in the registry — there can be two instances). The panel closes.
- **VS Code not running, a stale registry file, an extension from before the route (404), a hung host** → no rows and **no notes section at all**: no spinner, no error.
- No typo tolerance in notes: it would have to change the extension's own matching rules too.

## Categories: ⌘1 Mail, ⌘2 Notes, ⌘3 Slides

The default is **All** — every source in sections, and where apps are launched from (apps need no category). While the panel is key, a ⌘-digit filters to one source with more room: `⌘2` Notes (12 rows), `⌘3` Slides (24 hits); pressing the active one again, or `⌘0`, goes back to All. `⌘1` **Mail has its key and its indicator but no source yet**: one quiet line, *Mail search is not set up yet*. The mode is All again at every open.

- **Indicator**: the category's symbol takes the magnifier's place (accent colour), the placeholder reads `Search Notes`, and a small chip `Notes ⌘2` sits at the field's right end. Not compared against Spotlight's own ⌘1…⌘4 modes: with ⌘Space taken, the real Spotlight cannot be opened without sending keys blind.
- **The digits are key equivalents of the panel** (`KeyPanel.performKeyEquivalent` → `SearchMode.pressing(digit:)`), not rules of the global tap: with the panel closed ⌘1…⌘3 belong to the app in front. A digit that is not a category (⌘4…⌘9) is left alone.
- Adding a category is one line in `SearchMode.categories` plus its `case`; a source that is not ready says so through `sourceReady`.

## The slide engine is this app's child

`SlideEngine` + `SlideEnginePolicy`. Until 2026-12-12 `slide-search serve` was a permanent LaunchAgent (~1 GB of model in memory all day). Now:

- **Spawned when the panel opens** (not at the first key: it has an index and a model to load), if `/health` does not answer and our child is not already coming up: `~/.local/bin/slide-search serve --exit-on-stdin-eof --idle-exit 600`, stdout/stderr appended to `/tmp/slide-search-server.log`, spawn and exit logged in the app's log (`🔍 slide engine: …`).
- **It dies with us**: its stdin is a pipe we never write to; when this app quits, crashes or is redeployed the pipe closes and the engine exits. `applicationWillTerminate` and `tearDownForReplacement` also `terminate()` the child — **by the pid we spawned, never by name**. It also exits by itself after 600 s without a query.
- **Never two**: something already answering on 55131 (an engine found from a previous instance, or one started by hand) is simply used. A child that died within 5 s of its spawn is not respawned for a minute.
- **Words first, meaning later**: `/search` answers lexical hits as soon as the index is loaded and adds the semantic side once the model is in memory. Every answer carries `X-Semantic: loading | ready | failed` (`/health` has `"semantic"`). While `loading` the panel shows the word hits with a quiet *Loading semantic search…* line and a spinner under them, polls `/health` every 0.4 s, and when it turns `ready` asks the same query once more. `failed` → words only, no line. No header → an older engine, treated as ready. Engine not answering yet → *Slide search is starting…* in the slide section only, retried every 0.5 s; apps are unaffected.

## The look is Spotlight's

Victor's rule: pixel-identical chrome — *„exact același fond, culoare, aspect, tot identic"*. Measured on the real Spotlight of macOS 26.7 (dark), 2× Retina screenshots, both panels at the same spot over the same backdrop (`GET /test/victor-search/show`), then diffed. All numbers are in `SpotlightLook` / `SearchLayout`:

| what | value |
|---|---|
| panel | 640 × 56 pt bare; corner radius 28, continuous |
| material | `NSGlassEffectView` (regular), no tint; interior measures (21,21,21) over a (10,10,10) backdrop, same as Spotlight |
| magnifier | SF `magnifyingglass` 24 pt regular, `secondaryLabelColor`, centre (32.25, 28) from the panel's top-left |
| typed text | SF 26 regular, pure white (not `labelColor`), ink starts 61.5 pt from the left |
| placeholder | same font, `secondaryLabelColor` |
| caret | white 52% |
| field separator | 1 pt, 20 pt in from each side, 56 pt down, white 15% |
| rows | 56 pt tall, 10 pt in from the sides, first one 11 pt under the separator |
| selected row | white 15.5% plate, corner radius 18 continuous |
| app icon | 36 pt, 18 pt from the left, centre 0.5 pt under the row's |
| row title | SF 17 regular, pure white, starts 71 pt from the left |
| top hit at the field's right | the selected app's icon, 32 pt, centre 607 pt from the left |
| scroll knob | 3 pt wide, 3.5 pt from the right edge, white 27% |

What is deliberately or necessarily different: the placeholder says `Victor Search`; names are shown without `.app`; no inline completion pill, no "Search … tab" hint; no open/close animation; the position is not remembered or draggable. **The glass blurs less than Spotlight's**: Spotlight uses SwiftUI's private `Material._glass(_GlassVariant…size(.large)…)` (its binary also carries `_setContentBlurRadius:`); the public `NSGlassEffectView` has no such knob, so over a busy backdrop text behind the panel stays faintly legible (≤ 13/255 levels) where Spotlight shows mush. A black tint only darkens the base and does not hide it. Light appearance uses the same metrics with mirrored colours and was **not** measured against the real Spotlight.

Two traps found on the way: with a mouse plugged in the system turns an overlay scroller into the wide legacy one, which narrows the rows and lets the document scroll sideways — so the scroll view has **no system scroller**, only the knob; and once the panel grows past the bare pill the glass leaves a faint square-cornered halo around its rounded shape — the window's content is **clipped to the rounded shape** by a layer-backed container.

The slide grid has no Spotlight counterpart; it borrows the same insets, the same plate for the selection (radius 12) and `secondaryLabelColor` section labels.

## ⌘Space replaces Spotlight

*„înlocuiești cu totul command space-ul"* (2026-12-12). Space with **⌘ alone** opens Victor Search and, pressed again, closes it, like Spotlight (`VictorSearchKey.takes`, first rule of the keyDown path; the keyUp is swallowed with it). With ⌥, ⌃ or ⇧ the key stays the system's: ⌘⌥Space (Finder search), ⌃Space / ⌃⌥Space (input sources), ⌃⌘Space (emoji picker).

- **No system setting is changed.** Spotlight's own shortcut stays enabled in System Settings › Keyboard › Keyboard Shortcuts: this app's session tap swallows the key before Spotlight sees it (as it does ⌃⌘Q before macOS locks the screen). So whenever Victor Mac is not running, or its tap is off (no Accessibility grant; the seconds until the watchdog re-enables a tap macOS disabled), **⌘Space is Spotlight again by itself**.
- **Giving the key back without a redeploy**: `defaults write ro.victorrentea.macos-addons VictorSearch.commandSpace -bool false` — read on every ⌘Space (like `ScrollReversalSettings`), so it works at the next press, no restart. Back: `defaults delete ro.victorrentea.macos-addons VictorSearch.commandSpace`. A key never written means taken. No menu row.
- **Focus.** The panel is non-activating, so the app in front never stops being the active app: its window gets the keyboard back by itself the moment the panel is ordered out (Esc, ⌘Space again, a click elsewhere) — there is nothing to restore and nothing that can restore the wrong window. `fullScreenAuxiliary` + `canJoinAllSpaces` put it over a full-screen app's space. Launching an app or picking a slide activates that app instead, on purpose.
- Verified on 2026-12-12 with **one synthetic ⌘Space** (state read back, no Spotlight window on screen, the same app and focused window before and after). A synthetic event enters at the session tap like a hardware one, but the hardware path was not exercised by a test.

## Hooks (loopback only — `HttpAccessPolicy` refuses them from anywhere else)

- `GET /victor-search[?action=toggle|open|close|state|pick][&q=…][&mode=all|mail|notes|slides][&from=button]` → `{"open":…,"key":…,"mode":…,"apps":…,"notes":…,"slides":…,"frame":[x,y,w,h]}`. `action=open&q=…&mode=…` types and picks a category without keys (on an open panel too); `action=pick` is Return on the selection. `from=button` is the font bar's 🔍: its click has just closed the panel if it was up (the keyboard left), so a toggle within 0.3 s of a close is ignored.
- `GET /test/victor-search/render?appearance=dark|light&q=…[&state=apps|loading]&out=<png in a scratch dir>` — the panel drawn far off every screen into a PNG, written once the slides and their pictures are in. **No glass there** (the window server composites it; `cacheDisplay` does not see it): a flat stand-in with Spotlight's measured fill and rim. `mode=` picks a category; `state=apps` leaves notes and slides out, `state=nonotes` the notes, `state=loading` pins the *Loading semantic search…* line.
- `GET /test/victor-search/show?x=&top=&q=` — the real panel at a fixed spot of the primary screen (points from its left and top) with text typed: for photographing it where the real Spotlight was photographed. On screen and takes the keyboard — under `hands-off`.
- `GET /test/slide-search/goto?path=<deck copy in a scratch dir>&slide=N` — the navigation alone; the outcome is in the log. Refuses a path outside `/tmp`, `/private/tmp`, `/var/folders`: a test must not open a real deck.

Tests: `VictorSearchTests`, `SlideSearchTests`.
