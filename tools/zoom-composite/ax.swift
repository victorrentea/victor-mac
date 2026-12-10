import AppKit
import ApplicationServices
// ax dump [depth] | ax press "<description or title prefix>"
let args = CommandLine.arguments
guard let zoom = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "us.zoom.xos" }) else { print("no zoom"); exit(1) }
let app = AXUIElementCreateApplication(zoom.processIdentifier)
AXUIElementSetMessagingTimeout(app, 2)
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
func label(_ e: AXUIElement) -> (String, String, String, String) {
    (attr(e, kAXRoleAttribute) as? String ?? "?", attr(e, kAXTitleAttribute) as? String ?? "",
     attr(e, kAXDescriptionAttribute) as? String ?? "", (attr(e, kAXValueAttribute) as? String) ?? "")
}
let maxDepth = args.count > 2 && args[1] == "dump" ? Int(args[2]) ?? 9 : 9
func walk(_ e: AXUIElement, _ d: Int, _ f: (AXUIElement, Int) -> Bool) -> Bool {
    if d > 14 { return false }
    if f(e, d) { return true }
    for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { if walk(c, d + 1, f) { return true } }
    return false
}
let windows = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
if args.count > 2 && args[1] == "press" {
    let want = args[2]
    for w in windows {
        if walk(w, 0, { e, _ in
            let (_, t, d, _) = label(e)
            if t.hasPrefix(want) || d.hasPrefix(want) {
                let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
                print("pressed \(t)|\(d) -> \(r.rawValue)"); return true
            }
            return false }) { exit(0) }
    }
    print("not found: \(want)"); exit(2)
}
func frame(_ e: AXUIElement) -> String {
    var p = CGPoint.zero, z = CGSize.zero
    if let pv = attr(e, kAXPositionAttribute) { AXValueGetValue(pv as! AXValue, .cgPoint, &p) }
    if let sv = attr(e, kAXSizeAttribute) { AXValueGetValue(sv as! AXValue, .cgSize, &z) }
    return "(\(p.x),\(p.y) \(z.width)x\(z.height))"
}
if args.count > 2 && args[1] == "frames" {
    for w in windows { _ = walk(w, 0, { e, _ in
        let (r, t, d, _) = label(e)
        if d.contains(args[2]) || t.contains(args[2]) { print(r, d, frame(e)) }
        return false }) }
    exit(0)
}
for w in windows {
    _ = walk(w, 0, { e, d in
        if d > maxDepth { return false }
        let (r, t, de, v) = label(e)
        if !(t.isEmpty && de.isEmpty && v.isEmpty) || d < 1 {
            print(String(repeating: " ", count: d) + r + " t=\(t) d=\(de)" + (v.isEmpty ? "" : " v=\(v.prefix(120))"))
        }
        return false })
}
