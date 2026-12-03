import Foundation
import IOKit
import IOKit.hid

/// Is a mouse plugged in or paired right now (the Logi M650 L, or any other)?
///
/// ⌘⌃C asks this to decide whether to drop a screenshot on the clipboard before
/// the Claude window opens (Victor, 2026-12-03): with no mouse he is on the
/// trackpad, away from the desk, and pasting the screen into the fresh session is
/// the fast way to say "this"; at the desk with the mouse he points at things
/// himself and the clipboard must stay as it was.
///
/// **The rule:** an `IOHIDDevice` that declares Generic Desktop / Mouse (`1/2`)
/// among its `DeviceUsagePairs` and is not `Built-In`. The internal trackpad
/// declares `1/2` too, but carries `Built-In = Yes`; every other built-in node
/// (SPU sensors, keyboard backlight, BTM) and the Bose headset declare no `1/2`
/// at all — measured on this Mac that day with the mouse off.
///
/// Read from the IORegistry, not through an `IOHIDManager`: listing nodes needs
/// no Input Monitoring grant and opens nothing, so it costs a few ms per call
/// and cannot disturb the device.
enum ExternalMouse {
    static func isConnected() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"),
                                           &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if (property(service, "Built-In") as? Bool) == true { continue }
            let pairs = (property(service, "DeviceUsagePairs") as? [[String: Any]]) ?? []
            if pairs.contains(where: {
                ($0["DeviceUsagePage"] as? Int) == kHIDPage_GenericDesktop
                    && ($0["DeviceUsage"] as? Int) == kHIDUsage_GD_Mouse
            }) { return true }
        }
        return false
    }

    private static func property(_ service: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as NSString as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }
}
