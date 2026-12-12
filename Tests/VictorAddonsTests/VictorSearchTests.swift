import XCTest
@testable import VictorAddons

/// 🔍 Victor Search (⌘⌃3): the app matcher and ranker, the shared layout and its
/// arrows, the slide engine's lifecycle decisions, the HTTP hooks.
final class VictorSearchTests: XCTestCase {

    private let apps = ["Google Chrome", "Chrome Remote Desktop", "Microsoft PowerPoint", "Visual Studio Code",
                        "Xcode", "Calculator", "Calendar", "Safari", "IntelliJ IDEA", "Preview", "Terminal",
                        "System Settings", "Pokémon Café", "zoom.us", "PowerShell"]
        .map { AppEntry(name: $0, path: "/Applications/\($0).app") }

    private func names(_ q: String, usage: AppUsage = AppUsage(), now: Date = Date()) -> [String] {
        AppRanker.rank(query: q, apps: apps, usage: usage, now: now).map(\.app.name)
    }

    private func slide(_ n: Int, grade: Int = 3) -> SlideHit {
        SlideHit(deck: "A/Deck.pptx", path: "/d/Deck.pptx", slide: n, grade: grade)
    }

    // MARK: ⌘Space

    func testCommandSpaceAloneIsOursEveryOtherSpaceChordStaysTheSystems() {
        func takes(_ key: Int = 49, cmd: Bool = false, ctrl: Bool = false, opt: Bool = false, shift: Bool = false,
                   enabled: Bool = true) -> Bool {
            VictorSearchKey.takes(keyCode: key, command: cmd, control: ctrl, option: opt, shift: shift, enabled: enabled)
        }
        XCTAssertTrue(takes(cmd: true))
        XCTAssertFalse(takes(cmd: true, opt: true), "⌘⌥Space is Finder's search window")
        XCTAssertFalse(takes(ctrl: true), "⌃Space switches the input source")
        XCTAssertFalse(takes(ctrl: true, opt: true), "⌃⌥Space too")
        XCTAssertFalse(takes(cmd: true, ctrl: true), "⌃⌘Space is the emoji picker")
        XCTAssertFalse(takes(cmd: true, shift: true))
        XCTAssertFalse(takes(), "a plain space is a space")
        XCTAssertFalse(takes(opt: true))
        XCTAssertFalse(takes(48, cmd: true), "⌘Tab is not ours")
        XCTAssertFalse(takes(20, cmd: true), "⌘3 neither: Victor Search's other key needs ⌃ as well")
    }

    func testTheSwitchGivesCommandSpaceBackToSpotlight() {
        XCTAssertFalse(VictorSearchKey.takes(keyCode: 49, command: true, control: false, option: false, shift: false, enabled: false))
        XCTAssertEqual(VictorSearchKey.commandSpaceKey, "VictorSearch.commandSpace",
                       "the `defaults write` line in docs/victor-search.md names this key")
    }

    func testAKeyNeverWrittenMeansTaken() {
        let suite = "victor-search-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func read() -> Bool { defaults.object(forKey: VictorSearchKey.commandSpaceKey) as? Bool ?? true }
        XCTAssertTrue(read())
        defaults.set(false, forKey: VictorSearchKey.commandSpaceKey)
        XCTAssertFalse(read())
    }

    // MARK: Matching

    func testMatchKinds() {
        XCTAssertEqual(AppMatcher.match(query: "chr", name: "Chrome Remote Desktop"), .namePrefix)
        XCTAssertEqual(AppMatcher.match(query: "chr", name: "Google Chrome"), .wordPrefix)
        XCTAssertEqual(AppMatcher.match(query: "pow", name: "Microsoft PowerPoint"), .wordPrefix)
        XCTAssertEqual(AppMatcher.match(query: "point", name: "Microsoft PowerPoint"), .wordPrefix, "a CamelCase part is a word")
        XCTAssertEqual(AppMatcher.match(query: "code", name: "Visual Studio Code"), .wordPrefix)
        XCTAssertEqual(AppMatcher.match(query: "studio co", name: "Visual Studio Code"), .wordPrefix)
        XCTAssertEqual(AppMatcher.match(query: "vsc", name: "Visual Studio Code"), .initials)
        XCTAssertEqual(AppMatcher.match(query: "iji", name: "IntelliJ IDEA"), .initials)
        XCTAssertEqual(AppMatcher.match(query: "mp", name: "Microsoft PowerPoint"), .initials)
        XCTAssertNil(AppMatcher.match(query: "pow", name: "Pokémon Café"), "three letters are too few for a guess")
        XCTAssertNil(AppMatcher.match(query: "code", name: "Chrome Remote Desktop"), "letters scattered over several words")
        XCTAssertEqual(AppMatcher.match(query: "ettin", name: "System Settings"), .contains)
        XCTAssertEqual(AppMatcher.match(query: "chrmoe", name: "Google Chrome"), .typo, "two letters swapped")
        XCTAssertEqual(AppMatcher.match(query: "crome", name: "Google Chrome"), .typo, "a letter missed")
        XCTAssertEqual(AppMatcher.match(query: "safarri", name: "Safari"), .typo, "a letter doubled")
        XCTAssertEqual(AppMatcher.match(query: "pwpt", name: "Microsoft PowerPoint"), .subsequence)
        XCTAssertNil(AppMatcher.match(query: "xyz", name: "Google Chrome"))
        XCTAssertNil(AppMatcher.match(query: "", name: "Google Chrome"))
        XCTAssertNil(AppMatcher.match(query: "  ", name: "Google Chrome"))
    }

    func testFromTheFirstCharacterAndNoGuessesOnShortQueries() {
        XCTAssertEqual(AppMatcher.match(query: "p", name: "Preview"), .namePrefix)
        XCTAssertEqual(AppMatcher.match(query: "c", name: "Google Chrome"), .wordPrefix)
        XCTAssertNil(AppMatcher.match(query: "h", name: "Google Chrome"), "one letter inside a word finds nothing")
        XCTAssertNil(AppMatcher.match(query: "cx", name: "Google Chrome"), "two letters are not enough for a guess")
    }

    func testCaseAndDiacriticsDoNotMatter() {
        XCTAssertEqual(AppMatcher.match(query: "POKE", name: "Pokémon Café"), .namePrefix)
        XCTAssertEqual(AppMatcher.match(query: "café", name: "Pokemon Cafe"), .wordPrefix)
        XCTAssertEqual(AppMatcher.match(query: "ZOOM", name: "zoom.us"), .namePrefix)
    }

    func testWordsAndInitials() {
        XCTAssertEqual(AppMatcher.words("Microsoft PowerPoint"), ["microsoft", "powerpoint", "power", "point"])
        XCTAssertEqual(AppMatcher.words("zoom.us"), ["zoom", "us"])
        XCTAssertEqual(AppMatcher.initials("Visual Studio Code"), ["vsc"])
        XCTAssertEqual(AppMatcher.initials("IntelliJ IDEA"), ["ii", "iji"])
    }

    func testEditDistanceCountsASwapAsOne() {
        XCTAssertEqual(AppMatcher.editDistance("chrome", "chrome"), 0)
        XCTAssertEqual(AppMatcher.editDistance("chrmoe", "chrome"), 1)
        XCTAssertEqual(AppMatcher.editDistance("crome", "chrome"), 1)
        XCTAssertEqual(AppMatcher.editDistance("chrome", "safari"), 6)
        XCTAssertEqual(AppMatcher.editDistance("", "abc"), 3)
    }

    // MARK: Ranking

    func testPrefixOfTheNameFirstThenOfAWord() {
        XCTAssertEqual(names("chr"), ["Chrome Remote Desktop", "Google Chrome"])
        XCTAssertEqual(names("pow"), ["PowerShell", "Microsoft PowerPoint"])
        XCTAssertEqual(names("code"), ["Visual Studio Code", "Xcode"], "a word that starts with it before a name that holds it")
        XCTAssertEqual(names("vsc"), ["Visual Studio Code"])
        XCTAssertEqual(names("cal"), ["Calendar", "Calculator"], "same kind: the shorter name first")
    }

    func testTheAppHeLaunchesWinsTheTie() {
        var usage = AppUsage()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        usage.noteLaunch("/Applications/Google Chrome.app", at: now.addingTimeInterval(-3600))
        XCTAssertEqual(names("chr", usage: usage, now: now), ["Google Chrome", "Chrome Remote Desktop"])
        usage.noteLaunch("/Applications/Microsoft PowerPoint.app", at: now)
        XCTAssertEqual(names("pow", usage: usage, now: now).first, "Microsoft PowerPoint")
    }

    func testUsageFadesSoARecentHabitBeatsAnOldOne() {
        var usage = AppUsage()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for _ in 0..<3 { usage.noteLaunch("/Applications/Calculator.app", at: now.addingTimeInterval(-120 * 86400)) }
        usage.noteLaunch("/Applications/Calendar.app", at: now.addingTimeInterval(-86400))
        XCTAssertEqual(usage.launches["/Applications/Calculator.app"]?.count, 3)
        XCTAssertLessThan(usage.score("/Applications/Calculator.app", now: now), usage.score("/Applications/Calendar.app", now: now))
        XCTAssertEqual(usage.score("/Applications/Nothing.app", now: now), 0)
        XCTAssertEqual(names("cal", usage: usage, now: now), ["Calendar", "Calculator"])
    }

    func testGuessesComeLastAndOnlyWhenFewAppsStartThatWay() {
        XCTAssertEqual(names("chrmoe"), ["Google Chrome", "Chrome Remote Desktop"], "typos still find it")
        // "ter" starts Terminal; a launched-a-lot fuzzy match must not jump over it.
        var usage = AppUsage()
        usage.noteLaunch("/Applications/Preview.app")
        let hits = AppRanker.rank(query: "ter", apps: apps, usage: usage)
        XCTAssertEqual(hits.first?.app.name, "Terminal")
        XCTAssertTrue(hits.first?.match.isPrefix == true)
        // Many sure matches → no guesses at all.
        let many = (1...4).map { AppEntry(name: "Term \($0)", path: "/Applications/Term \($0).app") }
            + [AppEntry(name: "Tremor", path: "/Applications/Tremor.app")]
        XCTAssertEqual(AppRanker.rank(query: "ter", apps: many).map(\.match), [.namePrefix, .namePrefix, .namePrefix, .namePrefix])
    }

    func testAtMostFiveRows() {
        let many = (1...9).map { AppEntry(name: "Photo \($0)", path: "/Applications/Photo \($0).app") }
        XCTAssertEqual(AppRanker.rank(query: "ph", apps: many).count, AppRanker.maxRows)
    }

    func testUsageSurvivesTheDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("victor-search-\(UUID().uuidString)/usage.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(AppUsage.load(from: url), AppUsage(), "no file yet")
        var usage = AppUsage()
        usage.noteLaunch("/Applications/Safari.app", at: Date(timeIntervalSince1970: 1_800_000_000))
        usage.noteLaunch("/Applications/Safari.app", at: Date(timeIntervalSince1970: 1_800_000_100))
        usage.save(to: url)
        XCTAssertEqual(AppUsage.load(from: url).launches["/Applications/Safari.app"]?.count, 2)
    }

    // MARK: The index

    func testScanFindsAppsInRootsAndOneFolderDownWithoutDuplicates() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("victor-search-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        for path in ["Applications/Safari.app", "Applications/Utilities/Terminal.app", "Applications/Suite/Word.app",
                     "Applications/Suite/Deep/Hidden.app", "Applications/readme.txt", "Applications/.Trash.app",
                     "Home/Applications/Safari.app", "Home/Applications/Mine.app"] {
            try fm.createDirectory(at: dir.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let roots = ["Applications", "Applications/Utilities", "Home/Applications", "Missing"].map { dir.appendingPathComponent($0).path }
        let found = AppIndex.scan(roots: roots)
        XCTAssertEqual(found.map(\.name).sorted(), ["Mine", "Safari", "Terminal", "Word"])
        XCTAssertEqual(found.first { $0.name == "Safari" }?.path, dir.appendingPathComponent("Applications/Safari.app").path,
                       "the first root wins")
        XCTAssertEqual(found.first { $0.name == "Word" }?.path, dir.appendingPathComponent("Applications/Suite/Word.app").path)
    }

    func testTheRealIndexHasTheAppsHeLaunches() {
        let found = AppIndex.scan().map(\.name)
        XCTAssertTrue(found.contains("Safari"), "/System/Applications is scanned")
        XCTAssertTrue(found.contains("Terminal"), "…and its Utilities")
    }

    // MARK: Layout

    func testNothingFoundIsNoResultsArea() {
        let layout = SearchLayout(apps: 0, slides: [], note: false)
        XCTAssertEqual(layout.height, 0)
        XCTAssertEqual(SearchPlacement(x: 0, top: 500, room: 400).frame(results: 0).height, SearchLayout.fieldHeight,
                       "the bare pill, as tall as Spotlight's")
    }

    func testAppRowsUseSpotlightsMetrics() {
        let layout = SearchLayout(apps: 2, slides: [], note: false)
        XCTAssertEqual(layout.appRows, [CGRect(x: 10, y: 11, width: 620, height: 56), CGRect(x: 10, y: 67, width: 620, height: 56)])
        XCTAssertTrue(layout.dividers.isEmpty, "no slides: no divider")
        XCTAssertEqual(layout.height, 134)
    }

    func testDividerOnlyBetweenTwoSectionsThatBothExist() {
        XCTAssertEqual(SearchLayout(apps: 1, slides: [slide(1)], note: false).dividers.count, 1)
        XCTAssertEqual(SearchLayout(apps: 1, slides: [], note: true).dividers.count, 1, "a slides note is the slide section")
        XCTAssertTrue(SearchLayout(apps: 0, slides: [slide(1)], note: false).dividers.isEmpty)
        XCTAssertTrue(SearchLayout(apps: 2, slides: [], note: false).dividers.isEmpty)
        let both = SearchLayout(apps: 1, slides: [slide(1)], note: false)
        XCTAssertEqual(both.dividers.first?.minX, SearchLayout.contentInset)
        XCTAssertEqual(both.dividers.first?.height, 1)
        XCTAssertGreaterThan(both.headers[0].rect.minY, both.dividers[0].maxY)
        XCTAssertGreaterThan(both.dividers[0].minY, both.appRows[0].maxY)
    }

    func testSlidesWithoutAppsStartRightUnderTheField() {
        let layout = SearchLayout(apps: 0, slides: [slide(1)], note: false)
        XCTAssertEqual(layout.headers[0].rect.minY, SearchLayout.pad)
    }

    func testTiersBestFirstThreePerRowNothingOverlapsOrSticksOut() {
        let slides = [slide(1, grade: 1), slide(2, grade: 3), slide(3, grade: 1), slide(4, grade: 3), slide(5, grade: 3),
                      slide(6, grade: 3), slide(7, grade: 2)]
        let layout = SearchLayout(apps: 2, slides: slides, note: true)
        XCTAssertEqual(layout.headers.map(\.tier), [3, 2, 1])
        XCTAssertEqual(layout.cells.map(\.hit.slide), [2, 4, 5, 6, 7, 1, 3])
        XCTAssertEqual(layout.rows, [[0, 1, 2], [3], [4], [5, 6]])
        var boxes = layout.appRows + layout.headers.map(\.rect) + layout.cells.map { $0.thumb.union($0.caption) }
        boxes.append(layout.dividers[0]); boxes.append(layout.note!)
        for (i, a) in boxes.enumerated() {
            XCTAssertGreaterThanOrEqual(a.minX, SearchLayout.rowInset)
            XCTAssertLessThanOrEqual(a.maxX, SearchLayout.width - SearchLayout.rowInset)
            XCTAssertLessThanOrEqual(a.maxY, layout.height)
            for b in boxes[(i + 1)...] { XCTAssertFalse(a.intersects(b), "\(a) overlaps \(b)") }
        }
        XCTAssertEqual(layout.cells[2].thumb.maxX, SearchLayout.width - SearchLayout.contentInset, "three thumbnails fill the width")
    }

    // MARK: Arrows

    func testArrowsWalkTheAppsThenTheGrid() {
        // apps 0 1 — Strong: 0 1 2 / 3 — Maybe: 4
        let layout = SearchLayout(apps: 2, slides: (1...4).map { slide($0) } + [slide(5, grade: 2)], note: false)
        XCTAssertEqual(layout.move(from: .app(0), dx: 0, dy: 1), .app(1))
        XCTAssertEqual(layout.move(from: .app(1), dx: 0, dy: 1), .slide(0), "past the last app: the first slide")
        XCTAssertEqual(layout.move(from: .slide(1), dx: 0, dy: -1), .app(1), "above the grid: the last app")
        XCTAssertEqual(layout.move(from: .app(0), dx: 0, dy: -1), .app(0))
        XCTAssertEqual(layout.move(from: .slide(1), dx: 0, dy: 1), .slide(3), "the row's last when it is shorter")
        XCTAssertEqual(layout.move(from: .slide(3), dx: 0, dy: 1), .slide(4), "into the next tier")
        XCTAssertEqual(layout.move(from: .slide(4), dx: 0, dy: 1), .slide(4))
        XCTAssertEqual(layout.move(from: .slide(2), dx: 1, dy: 0), .slide(3), "sideways in reading order")
        XCTAssertEqual(layout.move(from: .slide(0), dx: -1, dy: 0), .slide(0))
        XCTAssertNil(layout.move(from: .app(0), dx: 1, dy: 0), "on an app row ←/→ stay with the text")
        XCTAssertNil(layout.move(from: nil, dx: 0, dy: 1))
    }

    func testDownFromTheLastAppWithNoSlidesStays() {
        let layout = SearchLayout(apps: 2, slides: [], note: true)
        XCTAssertEqual(layout.move(from: .app(1), dx: 0, dy: 1), .app(1))
        let onlySlides = SearchLayout(apps: 0, slides: [slide(1)], note: false)
        XCTAssertEqual(onlySlides.move(from: .slide(0), dx: 0, dy: -1), .slide(0))
    }

    func testPreselectedTheBestAppOnAPrefixElseTheFirstSlide() {
        let chrome = AppEntry(name: "Google Chrome", path: "/Applications/Google Chrome.app")
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .wordPrefix)], slides: 5), .app(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .initials)], slides: 5), .app(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .typo)], slides: 5), .slide(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .contains)], slides: 0), .app(0),
                       "a guess is still better than nothing")
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [], slides: 3), .slide(0))
        XCTAssertNil(SearchLayout.defaultSelection(apps: [], slides: 0))
    }

    func testAPointFindsItsRowOrItsSlide() {
        let layout = SearchLayout(apps: 1, slides: [slide(1), slide(2)], note: false)
        XCTAssertEqual(layout.hit(at: CGPoint(x: 300, y: 30)), .app(0))
        XCTAssertEqual(layout.hit(at: CGPoint(x: layout.cells[1].thumb.midX, y: layout.cells[1].caption.midY)), .slide(1))
        XCTAssertNil(layout.hit(at: CGPoint(x: 300, y: layout.dividers[0].midY)))
        XCTAssertEqual(layout.rect(of: .app(0)), layout.appRows[0])
        XCTAssertNil(layout.rect(of: .slide(9)))
    }

    // MARK: Where the panel goes

    func testCentredAQuarterDownGrowingDownwardsWithItsTopFixed() {
        let screen = CGRect(x: 1728, y: -200, width: 2560, height: 1400)
        let p = SearchPlacement(visibleFrame: screen)
        let bare = p.frame(results: 0)
        XCTAssertEqual(bare.size, CGSize(width: 640, height: 56))
        XCTAssertEqual(bare.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(bare.maxY, screen.maxY - screen.height * 0.22, accuracy: 1)
        let grown = p.frame(results: 400)
        XCTAssertEqual(grown.maxY, bare.maxY, "the field stays put")
        XCTAssertEqual(grown.height, 56 + 401)
        let huge = p.frame(results: 5000)
        XCTAssertEqual(huge.minY, screen.minY + 24, accuracy: 1, "never past the bottom: the rest scrolls")
    }

    // MARK: The engine

    func testSemanticStateFromHeaderAndHealth() {
        XCTAssertEqual(SemanticState(header: "loading"), .loading)
        XCTAssertEqual(SemanticState(header: " Ready "), .ready)
        XCTAssertEqual(SemanticState(header: "failed"), .failed)
        XCTAssertEqual(SemanticState(header: nil), .ready, "an engine from before the contract")
        XCTAssertEqual(SemanticState(header: "???"), .ready)
        XCTAssertEqual(SemanticState(healthBody: Data(#"{"ok": true, "slides": 5980, "semantic": "loading"}"#.utf8)), .loading)
        XCTAssertEqual(SemanticState(healthBody: Data(#"{"ok": true}"#.utf8)), .ready)
        XCTAssertEqual(SemanticState(healthBody: nil), .ready)
    }

    func testAnEngineIsSpawnedOnlyWhenNobodyAnswersAndOursIsNotAlreadyComingUp() {
        XCTAssertEqual(SlideEnginePolicy.onPanelOpen(healthAnswers: true, childRunning: false), .use,
                       "one left by a previous instance, or the old LaunchAgent")
        XCTAssertEqual(SlideEnginePolicy.onPanelOpen(healthAnswers: true, childRunning: true), .use)
        XCTAssertEqual(SlideEnginePolicy.onPanelOpen(healthAnswers: false, childRunning: true), .wait, "never a second one")
        XCTAssertEqual(SlideEnginePolicy.onPanelOpen(healthAnswers: false, childRunning: false), .spawn)
    }

    func testTheEngineDiesWithUsAndAfterTenIdleMinutes() {
        XCTAssertEqual(SlideEnginePolicy.arguments, ["serve", "--exit-on-stdin-eof", "--idle-exit", "600"])
    }

    func testAnEngineThatDiedAtOnceIsNotRespawnedForAMinute() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(SlideEnginePolicy.maySpawn(lastSpawn: nil, lastExit: nil, now: t))
        XCTAssertFalse(SlideEnginePolicy.maySpawn(lastSpawn: t, lastExit: t.addingTimeInterval(2), now: t.addingTimeInterval(10)))
        XCTAssertTrue(SlideEnginePolicy.maySpawn(lastSpawn: t, lastExit: t.addingTimeInterval(2), now: t.addingTimeInterval(63)))
        XCTAssertTrue(SlideEnginePolicy.maySpawn(lastSpawn: t, lastExit: t.addingTimeInterval(600), now: t.addingTimeInterval(601)),
                      "an idle exit is not a crash")
    }

    func testNotes() {
        XCTAssertEqual(SlideNote.semanticLoading.text, "Loading semantic search…")
        XCTAssertTrue(SlideNote.semanticLoading.spins)
        XCTAssertFalse(SlideNote.noMatch("zzz").spins)
        XCTAssertEqual(SlideNote.noMatch("zzz").text, "Nothing matches “zzz”")
    }

    // MARK: Categories

    func testCommandDigitsPickACategoryAndTheSameDigitOrZeroGoesBackToAll() {
        XCTAssertEqual(SearchMode.all.pressing(digit: 1), .mail)
        XCTAssertEqual(SearchMode.all.pressing(digit: 2), .notes)
        XCTAssertEqual(SearchMode.all.pressing(digit: 3), .slides)
        XCTAssertEqual(SearchMode.notes.pressing(digit: 2), .all, "the active one again: back to All")
        XCTAssertEqual(SearchMode.notes.pressing(digit: 3), .slides, "straight from one category to another")
        XCTAssertEqual(SearchMode.slides.pressing(digit: 0), .all)
        XCTAssertEqual(SearchMode.all.pressing(digit: 0), .all)
        XCTAssertNil(SearchMode.all.pressing(digit: 4), "not a category: the key goes on")
        XCTAssertNil(SearchMode.notes.pressing(digit: 9))
    }

    func testEveryCategoryHasItsOwnDigitTitleAndSymbolAndAppsNeedNone() {
        let categories = SearchMode.categories
        XCTAssertEqual(categories.map(\.digit), [1, 2, 3])
        XCTAssertEqual(categories.map(\.mode), [.mail, .notes, .slides])
        XCTAssertEqual(categories.map(\.title), ["Mail", "Notes", "Slides"])
        XCTAssertNil(SearchMode.all.category, "All is the default, and where apps are launched from")
        for mode in SearchMode.allCases where mode != .all { XCTAssertNotNil(mode.category, "\(mode) is reachable by a digit") }
    }

    func testTheDefaultIsAppsAndSlidesOnlyMailAndNotesHaveTheirOwnMode() {
        XCTAssertEqual(SearchMode.all.sources, [.all, .slides], "apps (the default itself) and slides")
        XCTAssertTrue(SearchMode.all.shows(.slides))
        XCTAssertFalse(SearchMode.all.shows(.notes), "notes are never asked or shown in the default list")
        XCTAssertFalse(SearchMode.all.shows(.mail))
        XCTAssertEqual(SearchMode.notes.sources, [.notes])
        XCTAssertEqual(SearchMode.mail.sources, [.mail])
        XCTAssertEqual(SearchMode.slides.sources, [.slides])
        for mode in SearchMode.allCases where mode != .all {
            XCTAssertFalse(mode.shows(.all), "\(mode): no app rows in a category")
            for other in SearchMode.allCases where other != .all && other != mode { XCTAssertFalse(mode.shows(other)) }
        }
        XCTAssertNil(SearchMode.notes.noteRows, "⌘2: every matching note, it scrolls")
        XCTAssertTrue(SearchMode.notes.noteLinks)
        XCTAssertGreaterThan(SearchMode.slides.slideHits, SearchMode.all.slideHits)
    }

    func testTwoBadgesInTheFieldGmailThenVSCode() {
        XCTAssertEqual(SearchMode.badges.map(\.mode), [.mail, .notes])
        XCTAssertEqual(SearchMode.badges.map(\.digit), [1, 2])
        XCTAssertEqual(SearchMode.slides.category?.badge, false, "Slides keeps its key, without a badge")
    }

    func testABadgeFindsItsIconOnThisMacOrFallsBackToASymbol() {
        for category in SearchMode.badges {
            let (image, source, _) = ModeBadge.icon(for: category)
            XCTAssertNotNil(image, "\(category.title): \(source)")
        }
        let (_, source, isSymbol) = ModeBadge.icon(for: SearchMode.slides.category!)
        XCTAssertEqual(source, "an SF Symbol")
        XCTAssertTrue(isSymbol)
    }

    func testMailHasItsKeyButNoSourceYet() {
        XCTAssertFalse(SearchMode.mail.sourceReady)
        XCTAssertTrue(SearchMode.notes.sourceReady && SearchMode.slides.sourceReady && SearchMode.all.sourceReady)
        XCTAssertEqual(SlideNote.notSetUp("Mail").text, "Mail search is not set up yet")
        XCTAssertFalse(SlideNote.notSetUp("Mail").spins)
    }

    // MARK: Three sections

    func testSectionsInOrderAppsNotesSlidesWithADividerBetweenTwoThatExist() {
        // one note with two lines, another with one
        let all = SearchLayout(apps: 1, noteGroups: [2, 1], slides: [slide(1)], note: false)
        XCTAssertEqual(all.dividers.count, 2)
        XCTAssertEqual(all.noteHeadings.count, 2)
        XCTAssertEqual(all.noteRows.count, 3)
        XCTAssertLessThan(all.appRows[0].maxY, all.dividers[0].minY)
        XCTAssertLessThan(all.dividers[0].maxY, all.noteHeadings[0].minY)
        XCTAssertEqual(all.noteRows[0].minY, all.noteHeadings[0].maxY, "a note's lines sit right under its heading")
        XCTAssertEqual(all.noteRows[1].minY, all.noteRows[0].maxY)
        XCTAssertGreaterThan(all.noteHeadings[1].minY, all.noteRows[1].maxY, "the next note's heading after a little air")
        XCTAssertEqual(all.noteRows[2].minY, all.noteHeadings[1].maxY)
        XCTAssertLessThan(all.noteRows[2].maxY, all.dividers[1].minY)
        XCTAssertLessThan(all.dividers[1].maxY, all.headers[0].rect.minY)
        XCTAssertEqual(all.noteRows[0].size, CGSize(width: 620, height: SearchLayout.noteRowHeight))
        XCTAssertLessThan(SearchLayout.noteRowHeight, SearchLayout.rowHeight, "a list of lines, not Spotlight's tall rows")

        XCTAssertEqual(SearchLayout(apps: 0, noteGroups: [2], slides: [slide(1)], note: false).dividers.count, 1)
        XCTAssertEqual(SearchLayout(apps: 1, noteGroups: [2], slides: [], note: false).dividers.count, 1)
        let alone = SearchLayout(apps: 0, noteGroups: [3], slides: [], note: false)
        XCTAssertTrue(alone.dividers.isEmpty, "notes alone: no divider")
        XCTAssertEqual(alone.noteHeadings[0].minY, SearchLayout.pad, "…and they start right under the field")
        XCTAssertEqual(alone.height, 2 * SearchLayout.pad + SearchLayout.noteHeadingHeight + 3 * SearchLayout.noteRowHeight)
        XCTAssertTrue(SearchLayout(apps: 0, noteGroups: [0], slides: [], note: false).noteHeadings.isEmpty, "no rows: no heading")
    }

    func testArrowsWalkAppsThenNotesThenTheGrid() {
        let layout = SearchLayout(apps: 1, noteGroups: [1, 1], slides: (1...4).map { slide($0) }, note: false)
        XCTAssertEqual(layout.move(from: .app(0), dx: 0, dy: 1), .note(0))
        XCTAssertEqual(layout.move(from: .note(0), dx: 0, dy: 1), .note(1))
        XCTAssertEqual(layout.move(from: .note(1), dx: 0, dy: 1), .slide(0))
        XCTAssertEqual(layout.move(from: .slide(2), dx: 0, dy: -1), .note(1), "above the grid: the last note")
        XCTAssertEqual(layout.move(from: .note(0), dx: 0, dy: -1), .app(0))
        XCTAssertNil(layout.move(from: .note(0), dx: 1, dy: 0), "on a note row ←/→ stay with the text")
        XCTAssertEqual(layout.move(from: .slide(1), dx: 0, dy: 1), .slide(3))
        let notesOnly = SearchLayout(apps: 0, noteGroups: [2], slides: [], note: false)
        XCTAssertEqual(notesOnly.move(from: .note(1), dx: 0, dy: 1), .note(1))
        XCTAssertEqual(notesOnly.move(from: .note(0), dx: 0, dy: -1), .note(0))
        XCTAssertEqual(layout.hit(at: CGPoint(x: 300, y: layout.noteRows[1].midY)), .note(1))
        XCTAssertEqual(layout.rect(of: .note(1)), layout.noteRows[1])
    }

    func testPreselectedAPrefixAppElseTheFirstNoteElseTheFirstSlide() {
        let chrome = AppEntry(name: "Google Chrome", path: "/Applications/Google Chrome.app")
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .wordPrefix)], notes: 3, slides: 5), .app(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [AppHit(app: chrome, match: .typo)], notes: 3, slides: 5), .note(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [], notes: 3, slides: 5), .note(0))
        XCTAssertEqual(SearchLayout.defaultSelection(apps: [], notes: 0, slides: 5), .slide(0))
    }

    // MARK: Notes

    private func group(_ uri: String, lines: [Int], urls: [String] = []) -> NoteGroup {
        NoteGroup(note: uri, uri: uri, hits: lines.map { NoteLine(line: $0, text: "line \($0)") }, urls: urls)
    }
    private func result(_ uri: String, lines: [Int], urls: [String] = [], port: Int = 1) -> NoteResult {
        NoteResult(group: group(uri, lines: lines, urls: urls), source: .live(port: port, token: "t", app: 9))
    }

    func testDecodesTheNotesWindowsAnswer() throws {
        let json = #"""
        {"ok":true,"notes":true,"count":150,"words":["kafka"],"groups":[
          {"note":"=== idei pentru workshop","uri":"untitled:Untitled-130","saved":false,"session":false,"modified":1797084188394,"open":true,
           "first":"=== idei pentru workshop","hits":[{"line":2,"text":"kafka: dead letter topic"},{"line":7,"text":"kafka streams"}],"urls":["https://kafka.apache.org"]},
          {"note":"notes.txt","uri":"file:///d/%23%23%23sesiuni/2026-12-10/notes.txt","saved":true,"session":true,"modified":null,"open":false,
           "first":"agenda","hits":[{"line":41,"text":"- Kafka streams la client"}],"urls":[]}]}
        """#
        let answer = try XCTUnwrap(NotesSearch.decode(Data(json.utf8), status: 200))
        XCTAssertEqual(answer.words, ["kafka"])
        XCTAssertEqual(answer.groups.map { $0.hits.map(\.line) }, [[2, 7], [41]])
        XCTAssertEqual(answer.groups[0].urls, ["https://kafka.apache.org"])
        XCTAssertEqual(answer.groups[0].marks, "unsaved")
        XCTAssertEqual(answer.groups[1].marks, "session · recent")
        XCTAssertEqual(answer.groups[1].first, "agenda")
    }

    func testAWindowWithoutNotesAnOldExtensionOrNoAnswerOffersNothing() {
        XCTAssertNil(NotesSearch.decode(Data(#"{"ok":true,"notes":false,"groups":[]}"#.utf8), status: 200), "a project window")
        XCTAssertNil(NotesSearch.decode(Data(#"{"ok":false,"error":"not found"}"#.utf8), status: 404), "an extension from before the route")
        let flat = #"{"ok":true,"notes":true,"words":["k"],"rows":[{"note":"a","uri":"u:1","line":3,"text":"k one"},{"note":"b","uri":"u:2","line":0,"text":"k"},{"note":"a","uri":"u:1","line":9,"text":"k two"}]}"#
        XCTAssertEqual(NotesSearch.decode(Data(flat.utf8), status: 200)?.groups.map { [$0.uri] + $0.hits.map { String($0.line) } }, [["u:1", "3", "9"], ["u:2", "0"]],
                       "a window not reloaded since 0.0.272 answers flat rows: still shown, grouped")
        XCTAssertNil(NotesSearch.decode(nil, status: nil), "VS Code gone, a stale registry file")
        XCTAssertEqual(NotesSearch.decode(Data(#"{"ok":true,"notes":true,"groups":[]}"#.utf8), status: 200)?.groups, [])
    }

    func testWindowsComeFromTheRegistryTheExtensionHostsPublish() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("victor-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"app":"vscode","port":57679,"token":"aa","pid":1,"ppid":2}"#.utf8).write(to: dir.appendingPathComponent("vscode-1.json"))
        try Data(#"{"app":"vscode","port":57728,"token":"bb","pid":3,"ppid":2}"#.utf8).write(to: dir.appendingPathComponent("vscode-3.json"))
        try Data("broken".utf8).write(to: dir.appendingPathComponent("vscode-9.json"))
        try Data(#"{"port":1,"token":"x"}"#.utf8).write(to: dir.appendingPathComponent("idea-4.json"))
        XCTAssertEqual(NotesSearch.windows(in: dir), [.init(port: 57679, token: "aa", app: 2), .init(port: 57728, token: "bb", app: 2)])
        XCTAssertEqual(NotesSearch.windows(in: dir.appendingPathComponent("missing")), [], "VS Code never ran: no live notes, no error")
    }

    func testNotesOfSeveralWindowsAreDealtInTurnAndCut() {
        let merged = NotesSearch.merge([[result("a", lines: [1], port: 1), result("b", lines: [2], port: 1), result("c", lines: [3], port: 1)],
                                        [], [result("z", lines: [10], port: 2)]], limit: 3)
        XCTAssertEqual(merged.map(\.group.uri), ["a", "z", "b"])
        XCTAssertEqual(merged.map(\.source), [.live(port: 1, token: "t", app: 9), .live(port: 2, token: "t", app: 9), .live(port: 1, token: "t", app: 9)],
                       "each note remembers the window it must be revealed in")
        XCTAssertEqual(NotesSearch.merge([], limit: 5), [])
    }

    func testInAllTheFirstFiveLinesGroupedWithoutLinks() {
        let found = [result("a", lines: [3, 0, 2], urls: ["https://x"]), result("b", lines: [5, 6, 7]), result("c", lines: [1])]
        let compact = NoteSection.make(found, maxRows: 5, links: false)
        XCTAssertEqual(compact.shape, [3, 2], "the third note has no room: no heading for it either")
        XCTAssertEqual(compact.results.map(\.group.uri), ["a", "b"])
        XCTAssertEqual(compact.items, [.line(group: 0, hit: 0), .line(group: 0, hit: 1), .line(group: 0, hit: 2),
                                       .line(group: 1, hit: 0), .line(group: 1, hit: 1)])
    }

    func testInTheNotesCategoryEveryGroupWholeWithItsLinks() {
        let found = [result("a", lines: [3, 0], urls: ["https://x", "https://y"]), result("b", lines: [5])]
        let full = NoteSection.make(found, maxRows: nil, links: true)
        XCTAssertEqual(full.shape, [4, 1])
        XCTAssertEqual(full.items, [.line(group: 0, hit: 0), .line(group: 0, hit: 1), .link(group: 0, url: 0), .link(group: 0, url: 1),
                                    .line(group: 1, hit: 0)])
        XCTAssertEqual(full.identity(of: full.items[0]), "a#3")
        XCTAssertEqual(full.identity(of: full.items[2]), "a@https://x")
        XCTAssertEqual(NoteSection.make([], maxRows: 5, links: false), NoteSection())
    }

    func testTheTypedWordsAreFoundInTheLineAccentsAndCaseIgnored() {
        let text = "Adopția AI în echipe: adoptia, AI"
        let ranges = NotesSearch.emphasis(in: text, words: ["adoptia", "ai"])
        XCTAssertEqual(ranges.map { (text as NSString).substring(with: $0) }, ["Adopția", "AI", "adoptia", "AI"])
        XCTAssertEqual(NotesSearch.emphasis(in: "kafka streams", words: ["kaf", "afka s"]).map(\.length), [7], "overlaps merge")
        XCTAssertEqual(NotesSearch.emphasis(in: "nothing here", words: ["zz", ""]), [])
    }

    func testNoteSearchURLCarriesTheQueryAndTheLimit() {
        XCTAssertEqual(NotesSearch.searchURL(port: 57728, query: "c++ și kafka", limit: 12)?.absoluteString,
                       "http://127.0.0.1:57728/note-search?q=c%2B%2B%20%C8%99i%20kafka&k=12")
    }

    func testWhenVSCodeWillNotComeUpASavedNoteIsOpenedAtItsLineAnUntitledOneCannot() {
        XCTAssertEqual(NotesOpener.fallback(path: "/Users/v/My Drive/###sesiuni/2026-12-10/notes.txt", line: 41),
                       .openFile(URL(string: "vscode://file/Users/v/My%20Drive/%23%23%23sesiuni/2026-12-10/notes.txt:42")!))
        XCTAssertEqual(NotesOpener.fallback(path: nil, line: 3), .giveUp, "an untitled tab lives only in VS Code")
    }

    func testBenchRoutePointsTheNotesSourceAtScratchPathsOnly() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/notes-source?registry=/tmp/r&manifest=/tmp/m.json&launch=0"),
                       .testVictorSearchNotesSource(registry: "/tmp/r", manifest: "/tmp/m.json", launch: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/notes-source"),
                       .testVictorSearchNotesSource(registry: nil, manifest: nil, launch: true), "no arguments: back to his own")
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/notes-source?manifest=/Users/x/.zshrc"), .unknown)
    }

    // MARK: The HTTP hooks

    func testRoutes() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search"), .victorSearch(.toggle, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?from=button"), .victorSearch(.toggle, button: true))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=close"), .victorSearch(.close, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=state"), .victorSearch(.state, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=explode"), .unknown)
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=open&q=kafka%20streams&mode=notes"),
                       .victorSearch(.open, button: false, query: "kafka streams", mode: .notes))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=open&mode=mail"), .victorSearch(.open, button: false, query: nil, mode: .mail))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=open&mode=apps"), .unknown, "apps need no category")
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/render?q=kafka&mode=slides&out=/tmp/x.png"),
                       .testVictorSearchRender(query: "kafka", dark: true, state: nil, mode: .slides, out: "/tmp/x.png"))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/render?appearance=light&q=uber%20eats&state=loading&out=/tmp/x.png"),
                       .testVictorSearchRender(query: "uber eats", dark: false, state: "loading", out: "/tmp/x.png"))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/render?out=/Users/x/.zshrc"), .unknown)
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/show?x=373&top=604&q=pow"),
                       .testVictorSearchShow(x: 373, top: 604, query: "pow"))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/victor-search/show?q=pow"), .unknown)
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/slide-search/goto?path=/Users/x/My%20Drive/Deck.pptx&slide=2"), .unknown,
                       "the test hook opens only copies in a scratch dir")
        XCTAssertEqual(TabletHttpServer.route(forPath: "/test/slide-search/goto?path=/tmp/Deck.pptx&slide=2"),
                       .testSlideSearchGoto(path: "/tmp/Deck.pptx", slide: 2))
    }

    func testOnlyThisMacMayOpenThePanel() {
        for path in ["/victor-search", "/victor-search?from=button", "/test/victor-search/render",
                     "/test/victor-search/show?x=1&top=1", "/test/slide-search/goto"] {
            XCTAssertFalse(HttpAccessPolicy.tabletMayCall(path), path)
            XCTAssertEqual(HttpAccessPolicy.decide(path: path, local: false, tokenValid: true, armed: true), .routeRefused)
            XCTAssertEqual(HttpAccessPolicy.decide(path: path, local: true, tokenValid: false, armed: true), .serve)
        }
    }
}
