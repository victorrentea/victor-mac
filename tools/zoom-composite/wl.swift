import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
print("count", list.count)
for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
    guard owner.lowercased().contains("zoom") || owner.contains("CptHost") else { continue }
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    print(w[kCGWindowNumber as String] ?? 0, owner, w[kCGWindowName as String] ?? "-", "on=\(w[kCGWindowIsOnscreen as String] ?? false)", "L=\(w[kCGWindowLayer as String] ?? 0)", b["X"] ?? 0, b["Y"] ?? 0, b["Width"] ?? 0, b["Height"] ?? 0)
}
