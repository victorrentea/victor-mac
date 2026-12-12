import Foundation

/// 🎧 The focus playlist (⌘⌃F) — a **random mix by Kirin** (youtube.com/@KirinNocturne,
/// one- and two-hour chillstep mixes), so the same key doesn't start the same
/// music every single time.
///
/// **Kirin, not "focus music" (2026-12-12).** It used to be YouTube's radio mix
/// seeded from a "Deep Work Music" track, and a radio wanders: within an hour
/// it played whatever YouTube filed under focus. Victor wants one artist's
/// chillstep, so the list is now Kirin's **uploads playlist** (`UU` + the
/// channel id after its `UC`): every entry is one of their mixes, and when one
/// ends YouTube moves on to the next upload of the same list — still Kirin.
///
/// The random start has to be done by us: a `v=` in the URL always wins over
/// `&index=` and `&shuffle=1`, so the only lever that moves is `v`, and to move
/// it we read what is *in* the list: the playlist page ships its first ~100
/// entries inline, one `lockupViewModel` per video, which is what
/// `videoIds(inPlaylistPage:)` reads. The picked id is opened with
/// `list=<uploads>` kept, so the tab is still recognisable as the focus tab.
enum FocusPlaylist {
    /// Kirin's channel id is `UCYaD_gOZ3aB5Px1CSCy2I6Q`; `UU…` is its uploads list.
    /// This constant is the thing to change to move the shortcut to other music.
    static let listId = "UUYaD_gOZ3aB5Px1CSCy2I6Q"

    /// One of Kirin's mixes ("Azure | Chillstep Mix 2026"), the fallback whenever
    /// the list can't be read (offline, YouTube changed its markup, a consent
    /// wall): a shortcut that opens the right music on a fixed mix beats one that
    /// opens nothing at all.
    static let seedVideoId = "0rcSzFFjGGc"

    static var seedUrl: String { watchUrl(videoId: seedVideoId) }

    static var playlistPageUrl: String { "https://www.youtube.com/playlist?list=\(listId)" }

    static func watchUrl(videoId: String) -> String {
        "https://www.youtube.com/watch?v=\(videoId)&list=\(listId)"
    }

    /// The list's videos, in page order, deduplicated. Parsed by scanning rather
    /// than with a regex over the whole page (~2 MB of HTML): each video is a
    /// `"contentId":"<id>","contentType":"LOCKUP_CONTENT_TYPE_VIDEO"` pair, and
    /// requiring the type right after the id keeps playlists, channels and
    /// shorts' other content ids out.
    static func videoIds(inPlaylistPage html: String) -> [String] {
        let idKey = "\"contentId\":\""
        let videoType = "\",\"contentType\":\"LOCKUP_CONTENT_TYPE_VIDEO\""
        var ids: [String] = []
        var seen = Set<String>()
        var cursor = html.startIndex
        while let keyRange = html.range(of: idKey, range: cursor..<html.endIndex) {
            cursor = keyRange.upperBound
            guard let idEnd = html.index(cursor, offsetBy: 11, limitedBy: html.endIndex),
                  html[idEnd...].hasPrefix(videoType) else { continue }
            let id = String(html[cursor..<idEnd])
            guard isValidVideoId(id), seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ids
    }

    /// YouTube ids are 11 characters of the URL-safe base64 alphabet. Anything
    /// else in that slot means the markup moved, and we'd rather fall back to the
    /// seed than build a watch URL out of whatever was there.
    static func isValidVideoId(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "-" || $0 == "_" }
    }

    /// A watch URL for a random video of the playlist page, falling back to the
    /// seed when the page yields nothing. `pick` is injected so the choice is testable.
    static func randomWatchUrl(fromPlaylistPage html: String,
                               pick: ([String]) -> String? = { $0.randomElement() }) -> String {
        guard let id = pick(videoIds(inPlaylistPage: html)) else { return seedUrl }
        return watchUrl(videoId: id)
    }

    /// Fetch the playlist page and hand back the URL to open. Always calls back — with
    /// `seedUrl` on any failure — so the caller has exactly one path.
    ///
    /// The request carries a desktop browser User-Agent because YouTube serves a
    /// different, list-less page to anything that doesn't look like a browser,
    /// and it goes out on an **ephemeral** session: this is a read of a public
    /// page, and it must not touch, or be shaped by, any cookie jar.
    static func resolveRandomUrl(timeout: TimeInterval = 4.0,
                                 completion: @escaping (String) -> Void) {
        guard let url = URL(string: playlistPageUrl) else { completion(seedUrl); return }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                         + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        // Without it URLSession lands on consent.youtube.com (measured 2026-12-12:
        // HTTP 200, no list, so every press opened the fallback mix). `SOCS=CAI`
        // is "consent declined", set on this one request only — the session stays
        // ephemeral and no cookie jar is involved.
        request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { data, _, _ in
            guard let data, let html = String(data: data, encoding: .utf8) else {
                completion(seedUrl); return
            }
            completion(randomWatchUrl(fromPlaylistPage: html))
        }.resume()
    }
}
