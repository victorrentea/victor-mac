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
        XCTAssertNil(layout.divider, "no slides: no divider")
        XCTAssertEqual(layout.height, 134)
    }

    func testDividerOnlyBetweenTwoSectionsThatBothExist() {
        XCTAssertNotNil(SearchLayout(apps: 1, slides: [slide(1)], note: false).divider)
        XCTAssertNotNil(SearchLayout(apps: 1, slides: [], note: true).divider, "a slides note is the slide section")
        XCTAssertNil(SearchLayout(apps: 0, slides: [slide(1)], note: false).divider)
        XCTAssertNil(SearchLayout(apps: 2, slides: [], note: false).divider)
        let both = SearchLayout(apps: 1, slides: [slide(1)], note: false)
        XCTAssertEqual(both.divider?.minX, SearchLayout.contentInset)
        XCTAssertEqual(both.divider?.height, 1)
        XCTAssertGreaterThan(both.headers[0].rect.minY, both.divider!.maxY)
        XCTAssertGreaterThan(both.divider!.minY, both.appRows[0].maxY)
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
        boxes.append(layout.divider!); boxes.append(layout.note!)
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
        XCTAssertNil(layout.hit(at: CGPoint(x: 300, y: layout.divider!.midY)))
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

    // MARK: The HTTP hooks

    func testRoutes() {
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search"), .victorSearch(.toggle, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?from=button"), .victorSearch(.toggle, button: true))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=close"), .victorSearch(.close, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=state"), .victorSearch(.state, button: false))
        XCTAssertEqual(TabletHttpServer.route(forPath: "/victor-search?action=explode"), .unknown)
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
