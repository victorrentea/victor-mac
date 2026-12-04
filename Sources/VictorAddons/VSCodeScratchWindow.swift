import AppKit
import ApplicationServices
import CoreGraphics

/// 📝 ⌘⌃B — bring the one VS Code window that has **no folder open** (Victor's
/// scratch pad of loose notes, `Untitled-N` and dated `notes.txt` tabs) to the
/// front, on the built-in Retina, with the keyboard in it.
///
/// There is always exactly one such window among several project windows, and
/// finding it by eye in the window switcher is the thing this key removes.
///
/// **How the window is told apart: by its title.** `window.title` is
/// `${rootName}${separator}⑂ ${activeRepositoryBranchName}${separator}…`
/// (Victor's own setting), so a window with no folder has an empty first
/// segment and its title *starts* with the `⑂` mark: `⑂ — Untitled-148●`,
/// while a project window reads `petclinic — ⑂ db26dec — …`. Neither
/// `AXDocument` (empty on every VS Code window) nor the window list offers
/// anything better, and reading the Explorer's "No Folder Opened" out of the
/// AX tree costs a deep walk per window.
enum VSCodeScratchWindow {
    static let bundleId = "com.microsoft.VSCode"

    /// A folder-less window, by its title (see the type's note).
    static func isFolderless(title: String) -> Bool {
        title.trimmingCharacters(in: .whitespaces).hasPrefix("⑂")
    }

    /// Where `window` (top-left-origin global coords, as AX gives them) lands on
    /// `area` (the Retina minus the menu bar, same coords): its size kept when
    /// it fits, clamped when it doesn't; its offset inside its current screen
    /// kept when the window is already on the Retina, else centred.
    static func placement(window: CGRect, area: CGRect) -> CGRect {
        let w = min(window.width, area.width)
        let h = min(window.height, area.height)
        let alreadyThere = area.intersects(window) && area.contains(CGPoint(x: window.midX, y: window.midY))
        var x = alreadyThere ? window.minX : area.midX - w / 2
        var y = alreadyThere ? window.minY : area.midY - h / 2
        x = min(max(x, area.minX), area.maxX - w)
        y = min(max(y, area.minY), area.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Runs off the main thread (AX round trips), activation hops to main.
    static func bringToFront() {
        guard let app = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == bundleId }) else {
            overlayInfo("📝 ⌘⌃B: VS Code is not running")
            NSSound.beep()
            return
        }
        let pid = app.processIdentifier
        guard let win = AXWindows.windows(pid: pid).first(where: {
            isFolderless(title: AXWindows.title(of: $0) ?? "")
        }) else {
            overlayInfo("📝 ⌘⌃B: no VS Code window without a folder")
            NSSound.beep()
            return
        }

        // Out of the Dock first: a minimized window ignores position and raise.
        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)

        if let area = retinaArea(), let frame = AXWindows.frame(of: win) {
            let target = placement(window: frame, area: area)
            if target != frame {
                var origin = target.origin, size = target.size
                if let p = AXValueCreate(.cgPoint, &origin) {
                    AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, p)
                }
                if let s = AXValueCreate(.cgSize, &size) {
                    AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, s)
                }
            }
        }

        AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        DispatchQueue.main.async {
            app.activate()
            // Activation brings the app's *own* last window forward; hand the
            // keyboard to ours once the app is frontmost.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) {
                AXUIElementPerformAction(win, kAXRaiseAction as CFString)
                AXWindows.focus(win)
            }
        }
        overlayInfo("📝 ⌘⌃B: VS Code scratch window → Retina, front")
    }

    /// The built-in display's bounds minus the menu bar, in the top-left-origin
    /// global coordinates AX positions windows with.
    private static func retinaArea() -> CGRect? {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success,
              let id = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else {
            return nil
        }
        let bounds = CGDisplayBounds(id)
        let menuBar: CGFloat = DispatchQueue.main.sync {
            NSScreen.physical.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0
        }
        return CGRect(x: bounds.minX, y: bounds.minY + menuBar,
                      width: bounds.width, height: bounds.height - menuBar)
    }
}
