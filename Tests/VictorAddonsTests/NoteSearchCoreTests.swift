import XCTest
@testable import VictorAddons

/// The notes searched from disk (VS Code closed) follow the SAME rules as the
/// extension's 🔎 box. These are the cases of `victor-vsc/test/note-search.test.js`,
/// one for one, on the Swift port (`NoteSearchCore`): whoever changes the rules
/// on one side finds the other side's tests in the way.
final class NoteSearchCoreTests: XCTestCase {
    private typealias Doc = NoteSearchCore.Doc

    // The same fixtures as the JS file.
    private let docs = [
        Doc(key: "a", label: "Untitled-130", text: "=== AI ROI ?\nhttps://dora.dev/guides/dora-metrics/\n- Adoption % de bug report\n- ROI: bug rate"),
        Doc(key: "b", label: "Untitled-102", text: "=== Cum definim rezultatele vizibile dupa adopția AI?\n  ✅ DORA"),
        Doc(key: "c", label: "notes.txt", text: "Kent Beck\n90% din skilluri"),
    ]

    private func labels(_ found: [NoteSearchCore.Found], in docs: [Doc]) -> [String] { found.map { docs[$0.doc].label } }

    // test('toate cuvintele trebuie să fie în notiță, fără diacritice și majuscule')
    func testAllWordsMustBeInTheNoteAccentsAndCaseIgnored() {
        XCTAssertEqual(labels(NoteSearchCore.search(docs, "dora ADOPTIA"), in: docs), ["Untitled-102"])
    }

    // test('liniile cu mai multe cuvinte urcă')
    func testLinesWithMoreWordsComeFirst() {
        let found = NoteSearchCore.search(docs, "roi bug")
        XCTAssertEqual(docs[found[0].doc].label, "Untitled-130")
        XCTAssertEqual(found[0].hits[0].text, "- ROI: bug rate")
    }

    // test('interogare goală = nimic')
    func testAnEmptyQueryFindsNothing() {
        XCTAssertEqual(NoteSearchCore.search(docs, "   "), [])
    }

    // test('linkurile ies o dată fiecare, fără punctuația de după')
    func testLinksOnceEachWithoutThePunctuationAfterThem() {
        XCTAssertEqual(NoteSearchCore.urls("vezi https://dora.dev/guides/dora-metrics/, apoi\nhttps://claude.ai/artifact/Kx si https://dora.dev/guides/dora-metrics/"),
                       ["https://dora.dev/guides/dora-metrics/", "https://claude.ai/artifact/Kx"])
    }

    // ── searchGroups: the same fixtures and expectations as the JS `searchGroups` tests ──

    private var notes: [Doc] {
        var a = Doc(key: "untitled:Untitled-130", label: "=== AI ROI ?",
                    text: "=== AI ROI ?\nhttps://dora.dev/guides/dora-metrics/\n- Adoption % de bug report\n- ROI: bug rate")
        a.modified = 300; a.saved = false
        var b = Doc(key: "untitled:Untitled-102", label: "=== Cum definim",
                    text: "=== Cum definim rezultatele vizibile dupa adopția AI?\n  ✅ DORA\n- bug rate si ROI")
        b.modified = 900; b.saved = false
        var c = Doc(key: "file:///d/%23%23%23sesiuni/2026-12-10/notes.txt", label: "notes.txt", text: "Kent Beck\n90% din skilluri\nroi\nbug")
        c.modified = 500; c.session = true
        return [a, b, c]
    }

    // test('grupuri în ordinea căsuței: notițele cu o linie mai densă întâi, apoi ordinea taburilor')
    func testGroupsInTheBoxesOrder() {
        let g = NoteSearchCore.groups(notes, "roi bug")
        XCTAssertEqual(g.map(\.note), ["=== AI ROI ?", "=== Cum definim", "notes.txt"])
        XCTAssertEqual(g[0].hits, [NoteLine(line: 3, text: "- ROI: bug rate"), NoteLine(line: 0, text: "=== AI ROI ?"),
                                   NoteLine(line: 2, text: "- Adoption % de bug report")])
        XCTAssertEqual(g[2].hits.map(\.line), [2, 3])
    }

    // test('forma grupului: primul rând, linkurile, salvat / sesiune')
    func testAGroupsShape() throws {
        let g = try XCTUnwrap(NoteSearchCore.groups(notes, "dora metrics").first)
        XCTAssertEqual(g, NoteGroup(note: "=== AI ROI ?", uri: "untitled:Untitled-130", saved: false, session: false, modified: 300,
                                    open: true, first: "=== AI ROI ?", hits: [NoteLine(line: 1, text: "https://dora.dev/guides/dora-metrics/")],
                                    urls: ["https://dora.dev/guides/dora-metrics/"]))
        let k = try XCTUnwrap(NoteSearchCore.groups(notes, "kent").first)
        XCTAssertEqual(k.note, "notes.txt")
        XCTAssertEqual(k.saved, true)
        XCTAssertEqual(k.session, true)
        XCTAssertEqual(k.urls, [])
    }

    // test('aceleași reguli ca search: … ultimul cuvânt pe jumătate')
    func testSameRulesAndAHalfTypedLastWord() {
        XCTAssertEqual(NoteSearchCore.groups(notes, "dora ADOPTIA").map(\.note), ["=== Cum definim"])
        XCTAssertEqual(NoteSearchCore.groups(notes, "kent be").first?.hits.first?.text, "Kent Beck")
        XCTAssertEqual(NoteSearchCore.groups(notes, "  "), [])
        XCTAssertEqual(NoteSearchCore.groups(notes, "zzqq"), [])
    }

    // test('cel mult 5 linii per notiță și k notițe; liniile lungi se scurtează; …')
    func testAtMostFiveLinesPerNoteAndKNotesLongLinesCut() {
        let many = [Doc(key: "a", label: "a", text: (0..<9).map { "kafka \($0)" }.joined(separator: "\n")),
                    Doc(key: "b", label: "b", text: "kafka " + String(repeating: "x", count: 500))]
        let g = NoteSearchCore.groups(many, "kafka")
        XCTAssertEqual(g[0].hits.map(\.line), [0, 1, 2, 3, 4])
        XCTAssertEqual(g[1].hits[0].text.count, 300)
        XCTAssertEqual(NoteSearchCore.groups(many, "kafka", k: 1).count, 1)
    }

    // ── what only the Swift side has ──

    func testFoldAndTermsAsInJavaScript() {
        XCTAssertEqual(NoteSearchCore.fold("Adopție ÎNTÂI șțăâî"), "adoptie intai staai")
        XCTAssertEqual(NoteSearchCore.terms("  Kafka\tSTREAMS \n ok "), ["kafka", "streams", "ok"])
        XCTAssertEqual(Doc(key: "k", label: "l", text: "a\r\nb\n").lines, ["a", "b", ""], "Windows line ends split like /\\r?\\n/")
    }

    func testNotesOfEqualDensityKeepTheTabsOrder() {
        let tabs = (0..<12).map { Doc(key: "k\($0)", label: "n\($0)", text: "kafka") }
        XCTAssertEqual(labels(NoteSearchCore.search(tabs, "kafka"), in: tabs), (0..<12).map { "n\($0)" }, "a stable sort, like JavaScript's")
    }

    // MARK: From disk

    private func bench() throws -> (dir: URL, disk: NotesDisk) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notes-disk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let disk = NotesDisk()
        disk.manifestURL = dir.appendingPathComponent("notes-manifest.json")
        return (dir, disk)
    }

    private func write(_ manifest: [[String: Any]], to disk: NotesDisk) throws {
        try JSONSerialization.data(withJSONObject: ["version": 1, "writtenAt": 1, "tabs": manifest]).write(to: disk.manifestURL)
    }

    func testABackupsTextStartsAfterItsHeaderRow() {
        XCTAssertEqual(NotesDisk.backupBody("untitled:Untitled-130 {\"typeId\":\"\"}\n=== AI ROI ?\n- bug rate"), "=== AI ROI ?\n- bug rate")
        XCTAssertEqual(NotesDisk.backupBody("untitled:Untitled-1 {}"), "", "a header and nothing else")
    }

    /// 2026-12-12: a preview showed "Inkafka: dead letter topic". The two letters were in the bench
    /// document itself (its typing accepted a suggestion), not added here — this pins that a line
    /// which STARTS with the match comes out of a backup, and is emphasised, exactly as written.
    func testALineThatStartsWithTheMatchIsExactlyTheLine() throws {
        let (dir, disk) = try bench()
        defer { try? FileManager.default.removeItem(at: dir) }
        let backup = dir.appendingPathComponent("hash")
        try Data("untitled:Untitled-1 {\"typeId\":\"\"}\n=== idei pentru workshop\nadopția AI în echipe\nkafka: dead letter topic\n".utf8).write(to: backup)
        try write([["uri": "untitled:Untitled-1", "label": "=== idei pentru workshop", "kind": "untitled", "backup": backup.path, "dirty": true]], to: disk)
        let hit = try XCTUnwrap(disk.search(query: "kafka", limit: 5)?.results.first?.group.hits.first)
        XCTAssertEqual(hit, NoteLine(line: 2, text: "kafka: dead letter topic"), "nothing of the header row, nothing before the word")
        XCTAssertEqual(NotesSearch.emphasis(in: hit.text, words: ["kafka"]), [NSRange(location: 0, length: 5)], "the bold run starts at the first character")
        XCTAssertEqual(NotesSearch.emphasis(in: "Kafka", words: ["kafka"]), [NSRange(location: 0, length: 5)], "…and may be the whole line")
        // the header row itself is never searched: its uri and meta are not note text
        XCTAssertEqual(disk.search(query: "typeId", limit: 5)?.results.count, 0)
        XCTAssertEqual(disk.search(query: "Untitled-1", limit: 5)?.results.count, 0)
    }

    func testSearchesSavedFilesBackupsAndInlineTextInTheTabsOrder() throws {
        let (dir, disk) = try bench()
        defer { try? FileManager.default.removeItem(at: dir) }
        let saved = dir.appendingPathComponent("notes.txt"), backup = dir.appendingPathComponent("hash1")
        try Data("agenda\n- Kafka streams la client".utf8).write(to: saved)
        try Data("untitled:Untitled-130 {\"typeId\":\"\"}\n=== idei\nkafka: dead letter topic".utf8).write(to: backup)
        try write([
            ["uri": "untitled:Untitled-130", "label": "=== idei", "kind": "untitled", "backup": backup.path, "dirty": true, "modified": 5],
            ["uri": "file://\(saved.path)", "label": "notes.txt", "kind": "saved", "path": saved.path, "session": true],
            ["uri": "untitled:Untitled-131", "label": "abia tastat", "kind": "untitled", "text": "kafka, ultimul rând tastat înainte de ⌘Q"],
            ["uri": "untitled:Untitled-9", "label": "gone", "kind": "untitled", "backup": dir.appendingPathComponent("missing").path],
        ], to: disk)
        let answer = try XCTUnwrap(disk.search(query: "KAFKA", limit: 50))
        XCTAssertEqual(answer.words, ["kafka"])
        XCTAssertEqual(answer.results.map(\.group.note), ["=== idei", "notes.txt", "abia tastat"], "a tab whose file is gone is left out")
        XCTAssertEqual(answer.results[0].group.hits, [NoteLine(line: 1, text: "kafka: dead letter topic")], "line numbers skip the backup's header")
        XCTAssertEqual(answer.results[0].group.saved, false)
        XCTAssertEqual(answer.results[1].group.session, true)
        XCTAssertEqual(answer.results[1].group.saved, true)
        XCTAssertEqual(answer.results.map(\.source), [.disk(path: nil), .disk(path: saved.path), .disk(path: nil)])
        XCTAssertEqual(answer.results[2].group.hits[0].text, "kafka, ultimul rând tastat înainte de ⌘Q")
    }

    func testNoManifestMeansNothingToSearchAndAnEditedFileIsReadAgain() throws {
        let (dir, disk) = try bench()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(disk.search(query: "kafka", limit: 5), "the extension never wrote one")
        let saved = dir.appendingPathComponent("a.txt")
        try Data("kafka".utf8).write(to: saved)
        try write([["uri": "file://\(saved.path)", "label": "a.txt", "kind": "saved", "path": saved.path]], to: disk)
        XCTAssertEqual(disk.search(query: "rabbit", limit: 5)?.results.count, 0)
        try Data("kafka and rabbitmq, a longer file".utf8).write(to: saved)
        XCTAssertEqual(disk.search(query: "rabbit", limit: 5)?.results.count, 1, "size and mtime changed: not the cached text")
    }

    func testOneHundredFiftyFiveNotesAreSearchedInMilliseconds() throws {
        let (dir, disk) = try bench()
        defer { try? FileManager.default.removeItem(at: dir) }
        var tabs: [[String: Any]] = []
        for i in 0..<155 {
            let file = dir.appendingPathComponent("n\(i).txt")
            let body = (0..<120).map { "line \($0) of note \(i): adopția AI, kafka streams, consumer lag \($0 % 7)" }.joined(separator: "\n")
            try Data(body.utf8).write(to: file)
            tabs.append(["uri": "file://\(file.path)", "label": "n\(i).txt", "kind": "saved", "path": file.path])
        }
        try write(tabs, to: disk)
        let cold = Date(); _ = disk.search(query: "kafka adoptia", limit: 50); let first = Date().timeIntervalSince(cold)
        let warm = Date(); let again = disk.search(query: "consumer lag 3", limit: 50); let second = Date().timeIntervalSince(warm)
        XCTAssertEqual(again?.results.count, 50)
        XCTAssertLessThan(second, 0.15, "warm: a keystroke must not wait (was \(second) s; cold \(first) s)")
    }
}
