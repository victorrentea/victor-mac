import Foundation

/// The rules of ⌥Tab in Chrome: ⌘Tab's gesture, for tabs.
///
/// Hold ⌥, tap Tab: the strip opens on the *previous* tab; each further Tab
/// moves on, ⇧Tab and ← go back, releasing ⌥ goes to the selected tab. A quick
/// ⌥Tab — released before `revealDelay` — flips to the previous tab with no
/// strip at all, exactly as a quick ⌘Tab flips apps.
///
/// Pure state: the keys come from `EventTapManager`, the list from the Chrome
/// extension (`victor-chrome/victor-addons/tab-switcher.js`), and what to do
/// about either leaves as `Effect`s for `ChromeTabSwitcher` to carry out.
struct ChromeTabSwitcherPolicy {

    struct Tab: Equatable {
        let id: Int
        let title: String
        /// Base64 PNG of the favicon, `nil` when Chrome had none to give.
        let icon: String?
    }

    enum Effect: Equatable {
        /// Start the clock that ends in `revealDue()`.
        case armReveal
        /// Draw (or redraw) the strip.
        case show(tabs: [Tab], index: Int)
        case hide
        case activate(Int)
        case close(Int)
    }

    /// Victor, 2026-12-12: twelve was fine, "even smaller" better; then, with
    /// thumbnails in: *"lasă doar 5 taburi, mai mari"*.
    static let limit = 5
    /// How long ⌥ must stay down before the strip is drawn.
    static let revealDelay: TimeInterval = 0.15

    static let tab = 48, escape = 53, left = 123, right = 124, w = 13, backtick = 50
    static let returnKey = 36, enter = 76, delete = 51, forwardDelete = 117

    /// The gesture's own copy of the list, frozen when it began: the order must
    /// not shift under the selection while ⌥ is held. Empty = no gesture.
    private(set) var tabs: [Tab] = []
    /// The tabs just past the strip's end, in order: when one is closed from
    /// the strip, the next of these takes the freed place (Victor, 2026-12-12:
    /// *"un alt tab să se alăture în listă"*). The extension sends more than
    /// `limit` for exactly this.
    private var reserve: [Tab] = []
    private(set) var index = 0
    private(set) var revealed = false
    /// The tab that was in front when the gesture began — releasing on it goes
    /// nowhere. An id rather than "index 0", because ⌥W can close it.
    /// `nowhere` when the gesture began in another app: every cell is a move.
    private var origin = nowhere
    private static let nowhere = -1

    var isActive: Bool { !tabs.isEmpty }

    /// ⌃Tab / ⌃⇧Tab with Chrome in front do nothing: ⌥Tab replaces Chrome's own
    /// next/previous tab (Victor, 2026-12-25). Only in Chrome — VS Code and
    /// Terminal keep theirs. With ⌘ or ⌥ added it is another chord.
    static func blocksControlTab(_ key: Int, control: Bool, otherModifiers: Bool, chromeInFront: Bool) -> Bool {
        key == tab && control && !otherModifiers && chromeInFront
    }

    /// A key went down. `held` = ⌥ is down (the gesture's modifier — it was ⌃
    /// for its first hour, 2026-12-12; Victor: *"poate fi opt-tab, nu ctrl-tab?"*).
    /// `snapshot` = the extension's latest list, most recent first — empty when
    /// it is not on the line. `chromeInFront` = our Chrome is the app in front.
    /// Returns whether the key is swallowed.
    ///
    /// **From another app the gesture starts on Chrome's current tab**, not on
    /// the one before it (Victor, 2026-12-12: *"ar putea merge opt-tab și când
    /// Chrome nu are focus?"*). Seen from Terminal, the tab showing in Chrome
    /// *is* the most recent other thing — the way ⌘Tab's first stop is the app
    /// you just left — so a quick ⌥Tab means "back to Chrome, where I was", and
    /// releasing on that first cell goes there instead of nowhere.
    mutating func keyDown(_ key: Int, held: Bool, shift: Bool, otherModifiers: Bool,
                          chromeInFront: Bool, snapshot: [Tab]) -> (swallow: Bool, effects: [Effect]) {
        guard isActive else {
            guard key == Self.tab, held, !otherModifiers,
                  snapshot.count >= (chromeInFront ? 2 : 1) else {
                return (false, [])
            }
            tabs = Array(snapshot.prefix(Self.limit))
            reserve = Array(snapshot.dropFirst(Self.limit))
            origin = chromeInFront ? tabs[0].id : Self.nowhere
            index = shift ? tabs.count - 1 : (chromeInFront ? 1 : 0)
            revealed = false
            return (true, [.armReveal])
        }
        // ⌥ is no longer down but we never saw it come up (the tap was disabled
        // for a moment). Let go of the keyboard rather than swallow it forever.
        guard held else { return (false, end()) }

        switch key {
        case Self.tab: return (true, move(shift ? -1 : 1))
        case Self.right: return (true, move(1))
        case Self.left, Self.backtick: return (true, move(-1))
        case Self.escape: return (true, end())
        case Self.returnKey, Self.enter: return (true, commit())
        case Self.w, Self.delete, Self.forwardDelete: return (true, close(index))
        default: return (true, [])          // as in ⌘Tab: other keys do nothing
        }
    }

    /// Swallowed while the gesture runs, so Chrome never sees half a keystroke.
    func swallowsKeyUp() -> Bool { isActive }

    mutating func modifierReleased() -> [Effect] {
        isActive ? commit() : []
    }

    mutating func revealDue() -> [Effect] {
        guard isActive, !revealed else { return [] }
        revealed = true
        return [.show(tabs: tabs, index: index)]
    }

    /// The pointer moved over a cell.
    mutating func hover(_ i: Int) -> [Effect] {
        guard isActive, revealed, tabs.indices.contains(i), i != index else { return [] }
        index = i
        return [.show(tabs: tabs, index: index)]
    }

    mutating func click(_ i: Int) -> [Effect] {
        guard isActive, tabs.indices.contains(i) else { return [] }
        index = i
        return commit()
    }

    /// The ✕ on a cell (or ⌥W / ⌥⌫ for the selected one): close that tab and
    /// let the next recent one join at the end. The strip stays up.
    mutating func close(_ i: Int) -> [Effect] {
        guard isActive, tabs.indices.contains(i) else { return [] }
        let closed = tabs.remove(at: i).id
        if !reserve.isEmpty { tabs.append(reserve.removeFirst()) }
        // Nothing left to choose between: only "where I am" remains (or nothing).
        guard tabs.count >= (origin == Self.nowhere ? 1 : 2) else {
            tabs = []
            return [.close(closed), .hide]
        }
        if i < index { index -= 1 }
        index = min(index, tabs.count - 1)
        revealed = true
        return [.close(closed), .show(tabs: tabs, index: index)]
    }

    /// Which cell of `old` was closed to give `new` — the strip animates that
    /// one out. `nil` when `new` is anything but "`old` minus one cell, with at
    /// most one tab joined at the end": a different list is simply redrawn.
    static func closedIndex(from old: [Tab], to new: [Tab]) -> Int? {
        guard !old.isEmpty, new.count == old.count || new.count == old.count - 1 else { return nil }
        let kept = Array(new.prefix(old.count - 1)).map(\.id)
        guard kept.count == old.count - 1 else { return nil }
        return old.indices.first { i in
            var ids = old.map(\.id)
            ids.remove(at: i)
            return ids == kept
        }
    }

    /// Give up without going anywhere.
    mutating func end() -> [Effect] {
        guard isActive else { return [] }
        tabs = []
        return [.hide]
    }

    private mutating func move(_ step: Int) -> [Effect] {
        index = (index + step + tabs.count) % tabs.count
        // A second key within the reveal delay means "I am walking the list":
        // show it now rather than let the selection move unseen.
        revealed = true
        return [.show(tabs: tabs, index: index)]
    }

    private mutating func commit() -> [Effect] {
        let target = tabs[index].id
        let effects: [Effect] = target == origin ? [.hide] : [.activate(target), .hide]
        tabs = []
        return effects
    }
}
