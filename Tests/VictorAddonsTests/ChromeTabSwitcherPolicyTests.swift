import XCTest
@testable import VictorAddons

/// The ⌥Tab gesture's rules. What matters most here is what is **swallowed**:
/// a key wrongly kept is a keyboard that stopped working in Chrome, a key
/// wrongly let through is Chrome switching tabs behind the strip.
final class ChromeTabSwitcherPolicyTests: XCTestCase {
    typealias P = ChromeTabSwitcherPolicy

    private func tabs(_ n: Int) -> [P.Tab] { (1...n).map { P.Tab(id: $0, title: "t\($0)", icon: nil) } }

    private func press(_ p: inout P, _ key: Int = P.tab, held: Bool = true, shift: Bool = false,
                       other: Bool = false, inFront: Bool = true, snapshot: [P.Tab]? = nil)
        -> (swallow: Bool, effects: [P.Effect]) {
        p.keyDown(key, held: held, shift: shift, otherModifiers: other, chromeInFront: inFront,
                  snapshot: snapshot ?? tabs(4))
    }

    // MARK: ⌃Tab

    func testControlTabIsBlockedOnlyInChrome() {
        XCTAssertTrue(P.blocksControlTab(P.tab, control: true, otherModifiers: false, chromeInFront: true))
        XCTAssertFalse(P.blocksControlTab(P.tab, control: true, otherModifiers: false, chromeInFront: false), "VS Code's own")
        XCTAssertFalse(P.blocksControlTab(P.tab, control: false, otherModifiers: false, chromeInFront: true), "a plain Tab")
        XCTAssertFalse(P.blocksControlTab(P.tab, control: true, otherModifiers: true, chromeInFront: true))
        XCTAssertFalse(P.blocksControlTab(P.w, control: true, otherModifiers: false, chromeInFront: true))
    }

    // MARK: when it steps aside

    func testLeavesTheKeyAloneWithoutTabs() {
        var p = P()
        XCTAssertFalse(press(&p, inFront: false, snapshot: []).swallow, "no extension on the line")
        XCTAssertFalse(press(&p, snapshot: tabs(1)).swallow)
        XCTAssertFalse(press(&p, snapshot: []).swallow)
        XCTAssertFalse(press(&p, held: false).swallow, "a plain Tab")
        XCTAssertFalse(press(&p, other: true).swallow, "⌘⌥Tab is someone else's")
        XCTAssertFalse(press(&p, P.w).swallow, "⌥W with no strip is Chrome's")
        XCTAssertFalse(p.isActive)
        XCTAssertFalse(p.swallowsKeyUp())
    }

    // MARK: the quick flip

    func testQuickPressGoesToThePreviousTabWithoutEverDrawing() {
        var p = P()
        let down = press(&p)
        XCTAssertTrue(down.swallow)
        XCTAssertEqual(down.effects, [.armReveal])
        XCTAssertEqual(p.modifierReleased(), [.activate(2), .hide])
        XCTAssertEqual(p.revealDue(), [], "the timer of a finished gesture draws nothing")
        XCTAssertFalse(p.isActive)
    }

    // MARK: from another app

    /// Seen from Terminal, Chrome's current tab is the most recent *other*
    /// thing: a quick ⌥Tab goes back to it, bringing Chrome forward.
    func testFromAnotherAppAQuickPressGoesToChromesCurrentTab() {
        var p = P()
        XCTAssertTrue(press(&p, inFront: false).swallow)
        XCTAssertEqual(p.modifierReleased(), [.activate(1), .hide])
    }

    func testFromAnotherAppTheStripOpensOnTheCurrentTabAndWalksFromThere() {
        var p = P()
        _ = press(&p, inFront: false)
        XCTAssertEqual(p.revealDue(), [.show(tabs: tabs(4), index: 0)])
        XCTAssertEqual(press(&p, inFront: false).effects, [.show(tabs: tabs(4), index: 1)])
        XCTAssertEqual(p.modifierReleased(), [.activate(2), .hide])
    }

    func testFromAnotherAppOneTabIsEnough() {
        var p = P()
        XCTAssertTrue(press(&p, inFront: false, snapshot: tabs(1)).swallow)
        XCTAssertEqual(p.modifierReleased(), [.activate(1), .hide])
    }

    // MARK: walking

    func testHoldRevealsOnThePreviousTabThenTabWalksAndWraps() {
        var p = P()
        _ = press(&p)
        XCTAssertEqual(p.revealDue(), [.show(tabs: tabs(4), index: 1)])
        XCTAssertEqual(press(&p).effects, [.show(tabs: tabs(4), index: 2)])
        XCTAssertEqual(press(&p).effects, [.show(tabs: tabs(4), index: 3)])
        XCTAssertEqual(press(&p).effects, [.show(tabs: tabs(4), index: 0)])
        XCTAssertEqual(press(&p, shift: true).effects, [.show(tabs: tabs(4), index: 3)])
        XCTAssertEqual(press(&p, P.left).effects, [.show(tabs: tabs(4), index: 2)])
        XCTAssertEqual(press(&p, P.right).effects, [.show(tabs: tabs(4), index: 3)])
        XCTAssertEqual(p.modifierReleased(), [.activate(4), .hide])
    }

    func testSecondTabBeforeTheDelayShowsTheStripAtOnce() {
        var p = P()
        _ = press(&p)
        XCTAssertEqual(press(&p).effects, [.show(tabs: tabs(4), index: 2)])
        XCTAssertEqual(p.revealDue(), [])
    }

    func testShiftTabStartsFromTheOldest() {
        var p = P()
        _ = press(&p, shift: true)
        XCTAssertEqual(p.modifierReleased(), [.activate(4), .hide])
    }

    func testReleasingOnTheCurrentTabGoesNowhere() {
        var p = P()
        _ = press(&p); _ = press(&p, shift: true)
        XCTAssertEqual(p.modifierReleased(), [.hide])
    }

    func testTheListIsFrozenForTheGestureAndCappedAtTheLimit() {
        var p = P()
        _ = press(&p, snapshot: tabs(20))
        XCTAssertEqual(p.tabs.count, P.limit)
        // A newer snapshot arriving mid-hold changes nothing.
        XCTAssertEqual(press(&p, snapshot: tabs(2)).effects, [.show(tabs: tabs(P.limit), index: 2)])
    }

    // MARK: what is swallowed while it is up

    func testEveryKeyIsSwallowedWhileHeldAndEscCancels() {
        var p = P()
        _ = press(&p)
        XCTAssertTrue(p.swallowsKeyUp())
        let other = press(&p, 0 /* A */)
        XCTAssertTrue(other.swallow)
        XCTAssertEqual(other.effects, [])
        let esc = press(&p, P.escape)
        XCTAssertTrue(esc.swallow)
        XCTAssertEqual(esc.effects, [.hide])
        XCTAssertEqual(p.modifierReleased(), [], "nothing left to commit")
    }

    /// The tap can miss ⌥ coming up (macOS disables a slow tap for a moment).
    /// The next key without ⌥ must end the gesture and reach the app — the
    /// alternative is a keyboard that is swallowed until a restart.
    func testAKeyWithoutTheModifierEndsAStuckGestureAndPasses() {
        var p = P()
        _ = press(&p)
        let typed = press(&p, 0, held: false)
        XCTAssertFalse(typed.swallow)
        XCTAssertEqual(typed.effects, [.hide])
        XCTAssertFalse(p.isActive)
    }

    // MARK: ⌥W

    func testWClosesTheSelectedTabAndKeepsWalking() {
        var p = P()
        _ = press(&p)                                  // on tab 2
        let closed = press(&p, P.w)
        XCTAssertEqual(closed.effects, [.close(2), .show(tabs: [tabs(4)[0], tabs(4)[2], tabs(4)[3]], index: 1)])
        XCTAssertEqual(p.modifierReleased(), [.activate(3), .hide])
    }

    func testClosingDownToOneTabEndsTheGesture() {
        var p = P()
        _ = press(&p, snapshot: tabs(2))
        XCTAssertEqual(press(&p, P.w).effects, [.close(2), .hide])
        XCTAssertFalse(p.isActive)
    }

    /// Closing the tab the gesture started on: "where I am" is then gone, so
    /// releasing on the first cell must still go somewhere.
    func testClosingTheOriginThenReleasingOnTheFirstCellActivatesIt() {
        var p = P()
        _ = press(&p); _ = press(&p, shift: true)      // back on the origin, tab 1
        _ = press(&p, P.w)
        XCTAssertEqual(p.modifierReleased(), [.activate(2), .hide])
    }

    func testDeleteClosesLikeW() {
        var p = P()
        _ = press(&p)
        XCTAssertEqual(press(&p, P.delete).effects.first, .close(2))
        XCTAssertEqual(press(&p, P.forwardDelete).effects.first, .close(3))
    }

    /// The strip holds `limit` tabs; the extension sends a few more so that a
    /// closed one is replaced by the next recent tab instead of leaving a hole.
    func testAClosedTabIsReplacedByTheNextRecentOne() {
        var p = P()
        let all = tabs(P.limit + 2)
        _ = press(&p, snapshot: all)                    // strip: 1…limit, selected 2
        let effects = press(&p, P.w).effects
        let expected = [all[0]] + all[2...P.limit]      // 2 gone, limit+1 joined at the end
        XCTAssertEqual(effects, [.close(2), .show(tabs: Array(expected), index: 1)])
        XCTAssertEqual(p.tabs.count, P.limit)
    }

    /// The ✕ on a cell that is not the selected one: the selection stays on
    /// the same tab, even when the hole opens before it.
    func testClosingAnotherCellWithTheMouseKeepsTheSelection() {
        var p = P()
        _ = press(&p); _ = press(&p)                    // selected: tab 3 (index 2)
        XCTAssertEqual(p.close(0), [.close(1), .show(tabs: [tabs(4)[1], tabs(4)[2], tabs(4)[3]], index: 1)])
        XCTAssertEqual(p.modifierReleased(), [.activate(3), .hide])
    }

    /// What the strip animates: only "one cell gone, at most one joined at the end".
    func testClosedIndexRecognisesACloseAndNothingElse() {
        let t = tabs(6)
        XCTAssertEqual(P.closedIndex(from: Array(t[0...3]), to: [t[0], t[2], t[3]]), 1, "closed, nothing joined")
        XCTAssertEqual(P.closedIndex(from: Array(t[0...3]), to: [t[0], t[2], t[3], t[4]]), 1, "closed, one joined")
        XCTAssertEqual(P.closedIndex(from: Array(t[0...3]), to: [t[0], t[1], t[2], t[4]]), 3, "the last one")
        XCTAssertEqual(P.closedIndex(from: Array(t[0...3]), to: [t[1], t[2], t[3]]), 0)
        XCTAssertNil(P.closedIndex(from: Array(t[0...3]), to: Array(t[0...3]).reversed()))
        XCTAssertNil(P.closedIndex(from: Array(t[0...3]), to: [t[0], t[1]]), "two gone")
        XCTAssertNil(P.closedIndex(from: [], to: []))
    }

    // MARK: the mouse

    func testHoverSelectsAndClickCommits() {
        var p = P()
        _ = press(&p)
        XCTAssertEqual(p.hover(3), [], "nothing is drawn yet, so nothing can be pointed at")
        _ = p.revealDue()
        XCTAssertEqual(p.hover(3), [.show(tabs: tabs(4), index: 3)])
        XCTAssertEqual(p.hover(3), [])
        XCTAssertEqual(p.click(2), [.activate(3), .hide])
        XCTAssertFalse(p.isActive)
    }
}
