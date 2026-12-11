// Probe: does Zoom expose participants' reactions / non-verbal feedback (✅ Yes, ❌ No,
// 👍, ✋ raised hand) through Accessibility? Run DURING a meeting, with the Participants
// panel open (docked or popped out):
//
//     swift scripts/zoom-ax-probe.swift            # matches only
//     swift scripts/zoom-ax-probe.swift --all      # the whole tree, to grep by hand
//
// Read-only: walks the AX tree of every zoom.us window, sends no input. Needs the
// Accessibility grant of the terminal that runs it.
import AppKit
import ApplicationServices

let dumpAll = CommandLine.arguments.contains("--all")
let keywords = ["yes", "no", "feedback", "reaction", "raise", "hand", "thumb", "clap",
                "go slower", "go faster", "coffee", "away", "✅", "❌", "👍", "✋", "emoji"]

guard let zoom = NSRunningApplication.runningApplications(withBundleIdentifier: "us.zoom.xos").first else {
    print("zoom.us is not running"); exit(1)
}
guard AXIsProcessTrusted() else { print("this terminal lacks the Accessibility grant"); exit(1) }

func attr(_ e: AXUIElement, _ name: String) -> String? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success, let v else { return nil }
    if let s = v as? String { return s.isEmpty ? nil : s }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
}

func children(_ e: AXUIElement) -> [AXUIElement] {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
    return (v as? [AXUIElement]) ?? []
}

var nodes = 0, hits = 0
func walk(_ e: AXUIElement, depth: Int, path: String) {
    nodes += 1
    guard depth < 40, nodes < 50_000 else { return }
    let role = attr(e, kAXRoleAttribute) ?? "?"
    let fields = [("title", attr(e, kAXTitleAttribute)), ("desc", attr(e, kAXDescriptionAttribute)),
                  ("value", attr(e, kAXValueAttribute)), ("help", attr(e, kAXHelpAttribute)),
                  ("id", attr(e, "AXIdentifier"))].compactMap { k, v in v.map { "\(k)=\($0.prefix(120))" } }
    let line = "\(String(repeating: "  ", count: depth))\(role) \(fields.joined(separator: " | "))"
    let text = fields.joined(separator: " ").lowercased()
    if dumpAll {
        print(line)
    } else if keywords.contains(where: { text.contains($0) }) {
        hits += 1
        print("\(path) → \(line.trimmingCharacters(in: .whitespaces))")
    }
    for (i, c) in children(e).enumerated() { walk(c, depth: depth + 1, path: "\(path)/\(i)") }
}

let app = AXUIElementCreateApplication(zoom.processIdentifier)
var wins: CFTypeRef?
AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &wins)
for (i, w) in ((wins as? [AXUIElement]) ?? []).enumerated() {
    print("=== window \(i): \(attr(w, kAXTitleAttribute) ?? "(untitled)")")
    walk(w, depth: 0, path: "w\(i)")
}
print("--- \(nodes) AX nodes walked, \(hits) matches")
