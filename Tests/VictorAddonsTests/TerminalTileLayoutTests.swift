import XCTest
@testable import VictorAddons

/// Where ⌘⌃A puts each Terminal window. Quadrants first; from the fifth window on a
/// Windows-style cascade *inside* one quadrant, each window pinned to the
/// quadrant's bottom-right corner so a pile never spills out of its quarter. And,
/// since 2026-12-03, above all: **a window that is already tiled is moved only as
/// much as it has to be** — the front of its pile goes to the keyboard and to the
/// sessions at work, everything else keeps its frame.
final class TerminalTileLayoutTests: XCTestCase {

    private typealias Rect = TerminalTileLayout.Rect

    /// A 2000×1200 display at the origin: quadrants are ~1000×600 each.
    private let display = Rect(x: 0, y: 0, w: 2000, h: 1200)
    private var quads: [Rect] { TerminalTileLayout.quadrants(of: display) }

    /// A small window that is not tiled anywhere — just opened, or dragged.
    private func win(_ x: Int, _ y: Int) -> Rect { Rect(x: x, y: y, w: 300, h: 200) }

    private func pile(_ n: Int, _ q: Int) -> [Rect] { TerminalTileLayout.cascade(count: n, in: quads[q]) }

    private func frames(_ w: [Rect], focused: Int? = nil, busy: Set<Int> = [],
                        claude: Set<Int> = []) -> [Rect] {
        TerminalTileLayout.frames(windows: w, display: display, focused: focused,
                                  busy: busy, claude: claude)
    }

    /// Which quadrant a frame sits in.
    private func home(_ r: Rect) -> Int? {
        quads.firstIndex { $0.x <= r.x && $0.y <= r.y && r.x2 <= $0.x2 && r.y2 <= $0.y2 }
    }

    /// Three single quadrants and a pile of three in the bottom-right, listed
    /// front-to-back the way a tile leaves them: the pile's smallest slot in front.
    private var tiledScreen: [Rect] {
        [quads[0], quads[1], quads[2], pile(3, 3)[2], pile(3, 3)[1], pile(3, 3)[0]]
    }

    // MARK: - Loose windows

    func testNoWindowsNoFrames() {
        XCTAssertEqual(frames([]), [])
    }

    func testOneLooseWindowTakesTheNearestQuadrant() {
        XCTAssertEqual(frames([win(1500, 800)]), [quads[3]])
    }

    func testFourLooseWindowsEachTakeTheQuadrantTheyAreIn() {
        let out = frames([win(1500, 800), win(100, 100), win(1500, 100), win(100, 800)])
        XCTAssertEqual(out, [quads[3], quads[0], quads[1], quads[2]])
    }

    /// Past four, the piles grow bottom-right first, then bottom-left — the half of
    /// the screen the hands work in — and the front-most window of a pile is its
    /// smallest slot.
    func testLooseWindowsPileBottomRightFirstFrontMostSmallest() {
        let out = frames((0..<7).map { _ in win(50, 50) })
        XCTAssertEqual(Set(out.prefix(3)), Set([quads[0], quads[1], quads[2]]))
        XCTAssertEqual(Array(out.suffix(4)), Array(pile(4, 3).reversed()))
    }

    func testEveryWindowGetsItsOwnFrameInsideAQuadrant() {
        for n in 1...32 {
            let out = frames((0..<n).map { i in win(i * 40 % 1700, i * 30 % 1000) })
            XCTAssertEqual(Set(out).count, n, "\(n) windows: two share a frame")
            for r in out { XCTAssertNotNil(home(r), "\(n) windows: \(r) is in no quadrant") }
        }
    }

    func testNoPileGrowsPastSevenWhileAnotherQuadrantHasRoom() {
        for n in 1...28 {
            let out = frames((0..<n).map { _ in win(50, 50) })
            let counts = (0..<4).map { q in out.filter { home($0) == q }.count }
            XCTAssertLessThanOrEqual(counts.max()!, TerminalTileLayout.maxDepth, "\(n): \(counts)")
        }
    }

    // MARK: - Minimal movement

    /// ⌘⌃A on a screen that is already tiled touches nothing.
    func testATiledScreenIsLeftExactlyAsItIs() {
        XCTAssertEqual(frames(tiledScreen), tiledScreen)
        XCTAssertEqual(frames(tiledScreen, claude: [0, 3, 5]), tiledScreen)
    }

    /// Tiling twice is tiling once.
    func testTilingTheResultAgainChangesNothing() {
        let once = frames((0..<9).map { i in win(i * 40, i * 30) })
        XCTAssertEqual(frames(once), once)
    }

    /// The case that asked for all of this: one full-screen terminal in front of a
    /// tiled screen. It goes on top of the bottom-right — the pile grows by one,
    /// and the window already there keeps its whole-quadrant frame, since that is
    /// the deepest slot of every pile.
    func testABigTerminalJoinsAPileAndNoOtherWindowMoves() {
        let tiled = [quads[0], quads[1], quads[2], quads[3]]
        let out = frames([display] + tiled, focused: 0)
        XCTAssertEqual(Array(out.dropFirst()), tiled)
        XCTAssertEqual(out[0], pile(2, 3)[1])
    }

    func testABigTerminalTakesAnEmptyQuadrantBeforeAnyPile() {
        let tiled = [quads[0], quads[1], quads[3]]
        let out = frames([display] + tiled, focused: 0)
        XCTAssertEqual(out, [quads[2]] + tiled)
    }

    /// Terminal rounds sizes down to whole cells, and a window dragged a little
    /// stays in the quadrant it was dragged in — both are still tiled there.
    func testASnappedOrNudgedWindowStillBelongsToItsQuadrant() {
        let snapped = Rect(x: quads[3].x, y: quads[3].y, w: quads[3].w - 13, h: quads[3].h - 17)
        XCTAssertEqual(TerminalTileLayout.tiledQuadrant(of: snapped, in: display), 3)
        let nudged = Rect(x: quads[1].x + 20, y: quads[1].y + 10, w: quads[1].w, h: quads[1].h)
        XCTAssertEqual(TerminalTileLayout.tiledQuadrant(of: nudged, in: display), 1)
    }

    /// A terminal over the left half ends exactly on the bottom-left quadrant's
    /// corner — it is still not tiled there.
    func testAHalfScreenWindowIsLoose() {
        let leftHalf = Rect(x: 2, y: 2, w: 998, h: 1198)
        XCTAssertNil(TerminalTileLayout.tiledQuadrant(of: leftHalf, in: display))
        XCTAssertNil(TerminalTileLayout.tiledQuadrant(of: display, in: display))
    }

    /// A terminal was closed and left a quadrant empty: one window comes out of the
    /// pile into it, the front-most, so the windows behind it keep their frames.
    func testAnEmptyQuadrantTakesTheFrontOfThePileAndTheRestStay() {
        let screen = [quads[0], quads[1], pile(3, 3)[2], pile(3, 3)[1], pile(3, 3)[0]]
        let out = frames(screen)
        XCTAssertEqual(out[2], quads[2])
        XCTAssertEqual(Array(out[3...4]), Array(screen[3...4]), "the rest of the pile moved")
        XCTAssertEqual(Array(out[0...1]), Array(screen[0...1]))
    }

    /// …but if a session is at work in that pile, it is the one that gets the room.
    func testAnEmptyQuadrantGoesToAWorkingSessionFirst() {
        let screen = [quads[0], quads[1], pile(3, 3)[2], pile(3, 3)[1], pile(3, 3)[0]]
        XCTAssertEqual(frames(screen, busy: [4])[4], quads[2])
    }

    // MARK: - The front of a pile

    /// A session mid-turn at the back of a pile is dealt the front slot; the
    /// windows that were in front of it each step one slot deeper.
    func testAWorkingSessionIsDealtTheFrontOfItsPile() {
        let out = frames(tiledScreen, busy: [5])
        XCTAssertEqual(out[5], pile(3, 3)[2])
        XCTAssertEqual(out[3], pile(3, 3)[1])
        XCTAssertEqual(out[4], pile(3, 3)[0])
        XCTAssertEqual(Array(out.prefix(3)), Array(tiledScreen.prefix(3)), "another quadrant moved")
    }

    /// An idle session is still a session, but not one worth re-stacking for.
    func testAnIdleSessionDoesNotReorderAPile() {
        XCTAssertEqual(frames(tiledScreen, claude: [5]), tiledScreen)
    }

    /// The keyboard is raised last, so it must be the front of its pile — not
    /// carried off to another quadrant.
    func testTheFocusedWindowIsDealtTheFrontOfItsOwnPile() {
        let out = frames(tiledScreen, focused: 5, busy: [4])
        XCTAssertEqual(out[5], pile(3, 3)[2])
        XCTAssertEqual(out[4], pile(3, 3)[1], "the working session comes right behind it")
        XCTAssertEqual(out[3], pile(3, 3)[0])
        XCTAssertEqual(Array(out.prefix(3)), Array(tiledScreen.prefix(3)))
    }

    /// Handing out the empty quadrants to loose windows: sessions before shells.
    func testLooseSessionsGetTheEmptyQuadrantsBeforeShells() {
        let shells = (0..<3).map { win(100 + $0 * 20, 100 + $0 * 20) }
        let sessions = (0..<3).map { win(1500 + $0 * 20, 800 + $0 * 20) }
        let out = frames(shells + sessions, claude: [3, 4, 5])
        for i in 3...5 { XCTAssertTrue(quads.contains(out[i]), "session \(i) is in a pile") }
    }

    // MARK: - Writing frames

    func testAWindowTerminalRoundedToCellsIsAlreadyInPlace() {
        let slot = quads[2]
        XCTAssertTrue(TerminalTileLayout.isInPlace(slot, on: slot))
        XCTAssertTrue(TerminalTileLayout.isInPlace(Rect(x: slot.x, y: slot.y, w: slot.w - 7, h: slot.h - 15), on: slot))
        XCTAssertFalse(TerminalTileLayout.isInPlace(Rect(x: slot.x + 1, y: slot.y, w: slot.w, h: slot.h), on: slot))
        XCTAssertTrue(TerminalTileLayout.isInPlace(Rect(x: slot.x, y: slot.y, w: slot.w + 5, h: slot.h - 10), on: slot),
                      "measured: a 862×540 slot comes back 867×530")
        XCTAssertFalse(TerminalTileLayout.isInPlace(Rect(x: slot.x, y: slot.y, w: slot.w - 40, h: slot.h), on: slot))
    }

    // MARK: - Screens that are not at the origin

    func testQuadrantsFollowASecondaryDisplaysOffset() {
        let second = Rect(x: -1440, y: -900, w: 1440, h: 900)
        let out = TerminalTileLayout.frames(windows: [win(-1400, -880)], display: second)
        XCTAssertEqual(out[0], TerminalTileLayout.quadrants(of: second)[0])
        XCTAssertEqual(out[0].x, -1440 + TerminalTileLayout.margin)
    }

    // MARK: - The cascade itself

    func testThePileIsPinnedToTheQuadrantsBottomRightCorner() {
        let quad = quads[3]
        for k in 1...7 {
            let pile = TerminalTileLayout.cascade(count: k, in: quad)
            XCTAssertEqual(pile.count, k)
            XCTAssertEqual(pile.first!, quad, "the deepest window is the whole quadrant")
            for r in pile {
                XCTAssertEqual(r.x2, quad.x2, "\(k): the right edge is nailed to the quadrant's")
                XCTAssertEqual(r.y2, quad.y2, "\(k): so is the bottom edge")
                XCTAssertTrue(r.x >= quad.x && r.y >= quad.y, "\(k): the pile stays in its quarter")
            }
        }
    }

    /// A step exposes a whole title bar of the window behind, and a narrow column
    /// of its left edge — enough to read which session it is and to see the Claude
    /// bubble spinning in it.
    func testEachStepExposesATitleBarAndAColumnOfTheLeftEdge() {
        let pile = TerminalTileLayout.cascade(count: 4, in: quads[3])
        for (a, b) in zip(pile, pile.dropFirst()) {
            XCTAssertEqual(b.y - a.y, TerminalTileLayout.titleStep)
            XCTAssertEqual(b.x - a.x, TerminalTileLayout.sideStep)
        }
    }

    /// The floor that defines "full": however many windows a quadrant ends up
    /// holding, the smallest of them still has half the quadrant's width and half
    /// its height — a quarter of its area.
    func testNoWindowEverShrinksBelowAQuarterOfItsQuadrant() {
        for k in 1...40 {
            for r in TerminalTileLayout.cascade(count: k, in: quads[3]) {
                XCTAssertGreaterThanOrEqual(r.w * 2, quads[3].w, "\(k) windows: \(r) is too narrow")
                XCTAssertGreaterThanOrEqual(r.h * 2, quads[3].h, "\(k) windows: \(r) is too short")
            }
        }
    }

    /// Two windows of a pile are never the same frame — one of them would be
    /// invisible behind the other.
    func testEverySlotOfAPileIsADistinctFrame() {
        for k in 1...40 {
            let slots = TerminalTileLayout.cascade(count: k, in: quads[3])
            XCTAssertEqual(Set(slots).count, k, "\(k) windows: two slots coincide")
        }
    }

    /// A window joining or leaving the front of a pile leaves the windows behind it
    /// where they were — what lets ⌘⌃A add or take one without touching the rest.
    func testAPileOneDeeperKeepsEverySlotItAlreadyHad() {
        for k in 1..<TerminalTileLayout.maxDepth {
            XCTAssertEqual(Array(pile(k + 1, 3).prefix(k)), pile(k, 3), "\(k) → \(k + 1)")
        }
    }

    // MARK: - Shrink animation

    func testAFullScreenTerminalGoingIntoAQuadrantIsAnimated() {
        XCTAssertTrue(TerminalTileLayout.shrinksVisibly(from: display, to: quads[0], display: display))
    }

    func testAQuadrantSizedTerminalJustSnaps() {
        let nearlyAQuadrant = Rect(x: 40, y: 30, w: 1000, h: 600)
        XCTAssertFalse(TerminalTileLayout.shrinksVisibly(from: nearlyAQuadrant, to: quads[1], display: display))
    }

    func testTheGlideStartsAtTheWindowAndEndsExactlyOnTheSlot() {
        let to = quads[3]
        XCTAssertEqual(TerminalTileLayout.frame(from: display, to: to, progress: 0), display)
        XCTAssertEqual(TerminalTileLayout.frame(from: display, to: to, progress: 1), to)
        XCTAssertEqual(TerminalTileLayout.frame(from: display, to: to, progress: 7), to)
    }

    func testTheGlideEasesOutCoveringMostOfTheWayEarly() {
        let mid = TerminalTileLayout.frame(from: display, to: quads[0], progress: 0.5)
        // Cubic ease-out: 87.5% of the way at half time — 2000 → ~1000 wide.
        XCTAssertEqual(mid.w, 2000 + Int((Double(quads[0].w - 2000) * 0.875).rounded()))
    }
}
