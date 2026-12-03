import AppKit
import ApplicationServices

/// A double-click on a window's title bar is ours: the same fill ↔ restore as
/// F3 (`WindowScreenMove.toggleFill`), but **gliding** instead of the jump
/// macOS's own Zoom makes on Terminal (2026-12-04, *"când fac dublu click pe
/// bara asta … mărirea ferestrei și micșorarea ei înapoi să se facă tot
/// progresiv, așa cum face ⌘⌃A"*).
///
/// Decided on the tap thread, because the second press has to be swallowed
/// before the app sees it — otherwise macOS zooms the window too and the two
/// resizes fight. So this is kept cheap, and runs only on the second press of
/// a double click (`clickState == 2`):
///
/// 1. **The window server** names the front-most normal window under the
///    pointer and its owner — no AX yet — and the press must be in its top
///    40 pt (`WindowScreenMovePolicy.inTitleStrip`).
/// 2. **One AX hit test through that app's element** (`AXWindows.app`, 0.1 s
///    cap: the system-wide element would mean the default timeout of seconds,
///    and capping *that* one changes the default for the whole process). The
///    title bar is what answers as the **window itself**, or as the title text
///    straight under it — measured on Terminal, Chrome's empty tab strip and
///    IntelliJ's header. A tab, a toolbar button or the content answers as
///    something deeper and is left to the app.
///
/// Only standard windows (`AXStandardWindow`), never this app's own, and not
/// when the user set "Double-click a window's title bar to" Minimize or
/// Do Nothing — that choice is theirs.
enum TitleBarDoubleClick {

    /// The window whose title bar is under `point` (AX top-left space), or nil.
    static func window(at point: CGPoint) -> AXUIElement? {
        let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
        if action == "Minimize" || action == "None" { return nil }

        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Front to back: the first normal window under the pointer is the one clicked.
        guard let top = list.first(where: { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { return false }
            return bounds.contains(point)
        }),
              let pid = top[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
              let dict = top[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict),
              WindowScreenMovePolicy.inTitleStrip(point, of: bounds) else { return nil }

        var raw: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXWindows.app(pid: pid),
                                               Float(point.x), Float(point.y), &raw) == .success,
              let hit = raw else { return nil }
        let window: AXUIElement
        switch string(hit, kAXRoleAttribute) {
        case kAXWindowRole:
            window = hit
        case kAXStaticTextRole:
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(hit, kAXParentAttribute as CFString, &parent) == .success,
                  let p = parent, CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
            window = p as! AXUIElement
            guard string(window, kAXRoleAttribute) == kAXWindowRole else { return nil }
        default:
            return nil
        }
        return string(window, kAXSubroleAttribute) == kAXStandardWindowSubrole ? window : nil
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &raw) == .success else { return nil }
        return raw as? String
    }
}
