import Foundation

/// The pure geometry behind ⌘⌃A tiling: given the frames of the Terminal windows
/// living on one display, decide where each of them goes.
///
/// It is a separate, dependency-free enum (no AppKit, no Accessibility) precisely
/// so the decisions below can be unit-tested — the same split as
/// `TerminalZoomSizeLockPolicy` and `TerminalZoomTargetPolicy`.
///
/// **Four windows fill the quadrants; the fifth and up cascade inside one.** A
/// quadrant holds a Windows-style pile: the deepest window *is* the whole
/// quadrant, and every window in front of it is a little smaller, pinned to the
/// quadrant's **bottom-right corner**, so it never leaves the quarter it belongs
/// to. What the shrinking exposes is an L of the window behind: `titleStep` (32 pt)
/// of height, which is a whole Terminal title bar, and `sideStep` (21 pt) of width
/// down the left, which is enough to see the Claude activity bubble spinning in a
/// session you are not looking at. Those two numbers are the entire design — the
/// pile is read along its top-left staircase, and a step has to be tall enough to
/// name the session and wide enough to show whether it is working. The horizontal
/// one started at twice the vertical and was cut to a third of that (2026-09-09):
/// a spinner needs a couple of characters, not a column, and every point spent on
/// the staircase is a point the terminals in the pile do not get.
///
/// The first cut of this (2026-09-08) stepped the extras down-right *without*
/// pinning them, so the pile walked out of its quadrant and shrank on both edges
/// at once. The second (2026-09-09) banned overlap altogether and cut a quadrant
/// into rows, which is worse still: four terminals sliced into rows are four
/// terminals you cannot use. 2026-09-09, after seeing both: *"like in Windows,
/// tiling of windows in a cascade style from larger to smaller, always bound"*.
///
/// **A pile is seven windows deep and no more** (`maxDepth`, 2026-09-09: *"max 7
/// terminals / quadrant"*) — past that the staircase is longer than a glance takes
/// in, and each step eats screen the terminal underneath needs. A window also
/// never shrinks past half the quadrant on either axis (a quarter of its area,
/// `minFraction`), which is the floor on small screens where six nominal steps
/// would not fit; `depth(in:)` is whichever of the two limits bites first.
///
/// **Loose windows fill the quadrants in a fixed order: empty ones first
/// (nearest), then the piles bottom-right, bottom-left, top-right, top-left**
/// (`fillOrder`), each one **to its depth** before the next is touched. The order
/// starts at the bottom because that is where the hands and the eyes already are —
/// the top of the screen is the half you glance at, the bottom the half you work
/// in. Past four full quadrants the extras go to the smallest pile and the steps
/// tighten rather than the windows shrinking without bound.
///
/// **Depth is z-order.** The front-most window of a pile is dealt its smallest
/// slot and the back-most the whole quadrant, so every window is in front of the
/// bigger one behind it and every title bar stays readable without `TerminalTiler`
/// re-stacking anything — which keeps the ⌘` cycle (it walks z-order) the same
/// after a tile as before it (2026-09-10: *"să pot merge înapoi pe terminalul
/// precedent"*). Get depth and z backwards and the pile is technically cascaded and
/// practically invisible (2026-09-08: *"restul sunt una sub alta"*). The only
/// windows the tile does raise are the ones it deals to the front of a pile on
/// purpose: the focused one and the sessions at work — see `frames`.
///
/// **History of the assignment.** Until 2026-12-03 it was a global re-deal on
/// every press: the window count decided every pile's depth, greedy nearest-pair
/// matching gave out the slots, the focused window was pulled onto the biggest
/// whole quadrant and every Claude session got first refusal on the quadrants with
/// nobody stacked on them. It was idempotent on an untouched screen, but one new
/// terminal re-dealt half of it, and the keyboard's pin evicted whoever was in the
/// best quadrant. `frames` now starts from where the windows already are and moves
/// only what it has to.
///
enum TerminalTileLayout {

    struct Rect: Hashable {
        let x: Int, y: Int, w: Int, h: Int
        var x2: Int { x + w }
        var y2: Int { y + h }
        var center: (Double, Double) { (Double(x) + Double(w) / 2, Double(y) + Double(h) / 2) }
    }

    /// Gap left between quadrants (and against the top of the screen).
    static let margin = 2

    /// Which quadrant fills first once all four are occupied: bottom-right, then
    /// bottom-left, top-right, top-left. Indices into `quadrants(of:)`.
    static let fillOrder = [3, 2, 1, 0]

    /// How much of the window behind is left showing at the top: a Terminal title
    /// bar is ~28 pt tall, so 32 exposes a whole one — the session's name.
    static let titleStep = 32

    /// …and how much at the left: enough for the Claude activity bubble of the
    /// window behind to show, and no more. It is a third of what it was, which is
    /// still two thirds of `titleStep` — the staircase reads diagonally, but its
    /// width comes straight out of the width of every terminal in the pile.
    static let sideStep = 21

    /// The smallest a cascaded window may get, as a divisor of the quadrant: half
    /// the width and half the height, i.e. a quarter of the quadrant's area.
    static let minFraction = 2

    /// How many windows one quadrant piles up before the next quadrant is started.
    /// Seven is a number of title bars the eye still reads as a list.
    static let maxDepth = 7

    /// Steps never fall below this, however crowded a quadrant gets — a step of
    /// zero would hide a window completely behind the one in front of it.
    static let minStep = 6

    // MARK: - Quadrants

    static func quadrants(of d: Rect) -> [Rect] {
        let hw = d.w / 2, hh = d.h / 2
        return [
            Rect(x: d.x + margin, y: d.y + margin, w: hw - margin, h: hh - margin),
            Rect(x: d.x + hw,     y: d.y + margin, w: hw - margin, h: hh - margin),
            Rect(x: d.x + margin, y: d.y + hh,     w: hw - margin, h: hh - margin),
            Rect(x: d.x + hw,     y: d.y + hh,     w: hw - margin, h: hh - margin),
        ]
    }

    // MARK: - Layout

    /// How many windows `quad` holds: `maxDepth`, unless the quadrant is too small
    /// to take that many nominal steps without breaking the `minFraction` floor —
    /// the deepest window plus as many steps as fit in the half of the quadrant
    /// that may be given away, whichever axis runs out first.
    static func depth(in quad: Rect) -> Int {
        let vertical = quad.h / minFraction / titleStep
        let horizontal = quad.w / minFraction / sideStep
        return min(maxDepth, 1 + max(1, min(vertical, horizontal)))
    }

    /// `count` windows cascading over `quad`, **deepest first**: slot 0 is the
    /// whole quadrant, and each one after it is stepped down-and-right from the
    /// quadrant's top-left corner while its bottom-right corner stays nailed to
    /// the quadrant's own — so the pile shrinks towards that corner and never
    /// spills onto a neighbouring quarter.
    ///
    /// The step is the nominal one (`titleStep` tall, `sideStep` wide) unless the
    /// quadrant is holding more windows than it comfortably fits, in which case it
    /// tightens so the last window still keeps half the quadrant's width and half
    /// its height. Dividing the *available spread* rather than shrinking each
    /// window in turn is what keeps the pile bounded however many terminals are
    /// open.
    static func cascade(count: Int, in quad: Rect) -> [Rect] {
        guard count > 1 else { return count == 1 ? [quad] : [] }
        let steps = count - 1
        let dy = max(minStep, min(titleStep,
                                  quad.h / minFraction / steps,
                                  quad.w * titleStep / sideStep / minFraction / steps))
        let dx = max(1, dy * sideStep / titleStep)
        return (0..<count).map { i in
            let offX = min(i * dx, quad.w / minFraction)
            let offY = min(i * dy, quad.h / minFraction)
            return Rect(x: quad.x + offX, y: quad.y + offY,
                        w: quad.w - offX, h: quad.h - offY)
        }
    }

    // MARK: - Who goes where

    /// How far a window's bottom-right corner may sit from its quadrant's and still
    /// count as tiled there. Terminal rounds every size down to whole character
    /// cells, so a window asked for a slot comes back up to a cell short of it — and
    /// with a large font a cell is 20-odd points.
    static let snapTolerance = 40

    /// The quadrant `window` is **already tiled in**, or nil if it is loose.
    ///
    /// Every slot of a pile shares one corner with its quadrant — the bottom-right
    /// (`cascade` nails it there) — so that corner is what says "this window is in
    /// that pile", whatever depth it sits at. The top-left must be inside the same
    /// quadrant too: a terminal spanning the left half ends exactly on the
    /// bottom-left quadrant's corner, and it is not tiled.
    static func tiledQuadrant(of window: Rect, in display: Rect) -> Int? {
        let t = snapTolerance
        return quadrants(of: display).firstIndex { q in
            abs(window.x2 - q.x2) <= t && abs(window.y2 - q.y2) <= t
                && window.x >= q.x - t && window.y >= q.y - t
        }
    }

    /// Target frame for every window, in the order given — which is their
    /// **front-to-back order on screen**.
    ///
    /// **A window that is already tiled stays in its quadrant** (2026-12-03: *"în
    /// general, încearcă să nu muți/reașezi terminalele de unde erau (dacă stau deja
    /// tiled) decât pe strictul necesar … cu minim redraw/resize pe celelalte"*).
    /// The tile used to be recomputed from scratch on every press — how many
    /// windows, so how deep each pile, so who gets which slot — and one new terminal
    /// was enough to re-deal half the screen. Now only three things move a window:
    ///
    /// 1. it is **loose** (`tiledQuadrant` is nil: full-screen, dragged off, just
    ///    opened) — it goes to an empty quadrant, nearest first, and when there is
    ///    none onto the first pile in `fillOrder` that still has room;
    /// 2. a quadrant is **empty** while another holds a pile — one window comes out
    ///    of the biggest pile into it, the most deserving one (see `rank`);
    /// 3. its **depth in its own pile** changes.
    ///
    /// **Depth in a pile is z-order, and the front of a pile is earned.** The
    /// window with the keyboard is dealt the front slot of its pile (it is the one
    /// raised last, so anywhere else it would cover the windows lying on it); then
    /// come the sessions **working right now** — `busy`, the spinner in their
    /// title, not the idle ✳ (same request: *"sesiunile în lucru să vină
    /// deasupra"*) — then everybody else in the order they already stand. A pile
    /// whose members and stacking did not change gets exactly the slots it had,
    /// because `cascade` depends on nothing but the quadrant and the count.
    ///
    /// `claude` (every window with a session, idle or not) only decides who goes
    /// first when windows are handed out — the loose ones and the one pulled into
    /// an empty quadrant — so a session gets a whole quadrant before a bare shell
    /// does. It does not reorder a pile: an idle session is not worth re-stacking
    /// the ⌘` cycle for.
    static func frames(windows: [Rect], display: Rect, focused: Int? = nil,
                       busy: Set<Int> = [], claude: Set<Int> = []) -> [Rect] {
        guard !windows.isEmpty else { return [] }
        let quads = quadrants(of: display)

        /// Who deserves to be seen most, low first; ties keep the z-order.
        func rank(_ i: Int) -> (Int, Int) {
            (i == focused ? 0 : busy.contains(i) ? 1 : claude.contains(i) ? 2 : 3, i)
        }
        /// Same, for the front of a pile: idle sessions are not promoted there.
        func pileRank(_ i: Int) -> (Int, Int) {
            (i == focused ? 0 : busy.contains(i) ? 1 : 2, i)
        }

        var members = [[Int]](repeating: [], count: quads.count)
        var loose: [Int] = []
        for i in windows.indices {
            if let q = tiledQuadrant(of: windows[i], in: display) { members[q].append(i) }
            else { loose.append(i) }
        }

        // 1. Loose windows, most deserving first, so they get the empty quadrants.
        for i in loose.sorted(by: { rank($0) < rank($1) }) {
            let (cx, cy) = windows[i].center
            func distance(_ q: Int) -> Double {
                let (qx, qy) = quads[q].center
                return (qx - cx) * (qx - cx) + (qy - cy) * (qy - cy)
            }
            let empty = fillOrder.filter { members[$0].isEmpty }
            let roomy = fillOrder.first { members[$0].count < depth(in: quads[$0]) }
            let q = empty.min { distance($0) < distance($1) }
                ?? roomy
                ?? fillOrder.min { members[$0].count < members[$1].count }!
            members[q].append(i)
        }

        // 2. No quadrant stays empty while another one is piled.
        for q in fillOrder where members[q].isEmpty {
            guard let from = fillOrder.max(by: { members[$0].count < members[$1].count }),
                  members[from].count > 1,
                  let pick = members[from].min(by: { rank($0) < rank($1) }) else { break }
            members[from].removeAll { $0 == pick }
            members[q].append(pick)
        }

        // 3. Each pile dealt front to back: front-most member, smallest slot.
        var out = windows
        for (q, ms) in members.enumerated() where !ms.isEmpty {
            let slots = cascade(count: ms.count, in: quads[q])
            for (k, i) in ms.sorted(by: { pileRank($0) < pileRank($1) }).enumerated() {
                out[i] = slots[ms.count - 1 - k]
            }
        }
        return out
    }

    /// Whether a window is already on `slot`, so writing the frame again would only
    /// make Terminal reflow for nothing. Same corner, and a size within a character
    /// cell of the slot's — Terminal rounds sizes to whole cells, **either way**:
    /// measured 2026-12-03, a 862×540 slot came back 867×530.
    static func isInPlace(_ window: Rect, on slot: Rect) -> Bool {
        window.x == slot.x && window.y == slot.y
            && abs(slot.w - window.w) <= cellSlack
            && abs(slot.h - window.h) <= cellSlack
    }

    /// The most a Terminal window's size comes back off the size it was given.
    static let cellSlack = 24

    // MARK: - Shrink animation

    /// Whether the window being typed in is **big** — at least half the screen — and
    /// is about to land in a slot clearly smaller than itself. Then the jump is
    /// animated instead of done in one go (2026-12-03: *"dacă când apăs e un
    /// terminal în față mare, animează-l cât se micșorează într-unul dintre
    /// cadrane"*): a full-screen terminal that vanishes into a quarter in one frame
    /// leaves the eye with no idea which quarter it went to, and it is the one
    /// window you were reading. A window already about quadrant-sized moves too
    /// little for an animation to tell you anything, so it still just snaps.
    static func shrinksVisibly(from: Rect, to: Rect, display: Rect) -> Bool {
        let area = from.w * from.h
        return area * 2 >= display.w * display.h && area * 2 >= to.w * to.h * 3
    }

    /// The frame `progress` (0…1) of the way from `a` to `b`, eased out (cubic):
    /// it leaves fast and settles gently, so the eye follows it to where it lands.
    static func frame(from a: Rect, to b: Rect, progress: Double) -> Rect {
        let t = min(max(progress, 0), 1)
        let e = 1 - pow(1 - t, 3)
        func mix(_ p: Int, _ q: Int) -> Int { p + Int((Double(q - p) * e).rounded()) }
        return Rect(x: mix(a.x, b.x), y: mix(a.y, b.y), w: mix(a.w, b.w), h: mix(a.h, b.h))
    }

}
