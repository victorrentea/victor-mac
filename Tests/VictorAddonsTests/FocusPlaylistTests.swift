import XCTest
@testable import VictorAddons

final class FocusPlaylistTests: XCTestCase {

    /// A playlist page, shrunk to the shape the parser actually depends on: one
    /// `lockupViewModel` per video, its `contentId` followed by the video type.
    private func playlistPage(ids: [String]) -> String {
        let items = ids.map { id in
            """
            {"lockupViewModel":{"contentImage":{"thumbnailViewModel":{}},\
            "contentId":"\(id)","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",\
            "metadata":{"title":{"content":"Mix"}}}}
            """
        }.joined(separator: ",")
        return "{\"contents\":[\(items)]}"
    }

    func testReadsTheListVideosInPageOrder() {
        let html = playlistPage(ids: ["0rcSzFFjGGc", "MiAsgo9k0RM", "LhMyAYil3N8"])
        XCTAssertEqual(FocusPlaylist.videoIds(inPlaylistPage: html),
                       ["0rcSzFFjGGc", "MiAsgo9k0RM", "LhMyAYil3N8"])
    }

    /// A duplicate would weight the random pick towards it.
    func testDropsDuplicates() {
        let html = playlistPage(ids: ["0rcSzFFjGGc", "MiAsgo9k0RM", "0rcSzFFjGGc"])
        XCTAssertEqual(FocusPlaylist.videoIds(inPlaylistPage: html),
                       ["0rcSzFFjGGc", "MiAsgo9k0RM"])
    }

    /// Other lockups (a playlist, a channel) carry content ids too; only videos count.
    func testIgnoresContentThatIsNotAVideo() {
        let html = """
        "contentId":"PLabcdefghijklmnop","contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST",\
        "contentId":"abcdefghijk","contentType":"LOCKUP_CONTENT_TYPE_PLAYLIST",\
        "contentId":"MiAsgo9k0RM","contentType":"LOCKUP_CONTENT_TYPE_VIDEO"
        """
        XCTAssertEqual(FocusPlaylist.videoIds(inPlaylistPage: html), ["MiAsgo9k0RM"])
    }

    func testIgnoresIdsWithCharactersAVideoIdCannotHave() {
        let html = """
        "contentId":"abc def.ghi","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",\
        "contentId":"MiAsgo9k0RM","contentType":"LOCKUP_CONTENT_TYPE_VIDEO"
        """
        XCTAssertEqual(FocusPlaylist.videoIds(inPlaylistPage: html), ["MiAsgo9k0RM"])
    }

    func testRandomUrlKeepsKirinsListAndOnlyMovesTheVideo() {
        let html = playlistPage(ids: ["0rcSzFFjGGc", "qXQ6wEipSug"])
        let url = FocusPlaylist.randomWatchUrl(fromPlaylistPage: html) { $0.last }
        XCTAssertEqual(url,
            "https://www.youtube.com/watch?v=qXQ6wEipSug&list=UUYaD_gOZ3aB5Px1CSCy2I6Q")
    }

    /// Offline, or after YouTube reshapes its markup, the shortcut still has to
    /// open Kirin — just always the same mix.
    func testFallsBackToTheSeedWhenThePageYieldsNothing() {
        XCTAssertEqual(FocusPlaylist.randomWatchUrl(fromPlaylistPage: "<html>consent</html>"),
                       FocusPlaylist.seedUrl)
        XCTAssertEqual(FocusPlaylist.seedUrl,
            "https://www.youtube.com/watch?v=0rcSzFFjGGc&list=UUYaD_gOZ3aB5Px1CSCy2I6Q")
    }

    /// The uploads list of a channel is its id with `UC` swapped for `UU`.
    func testListIsKirinsUploads() {
        XCTAssertEqual(FocusPlaylist.listId, "UU" + "YaD_gOZ3aB5Px1CSCy2I6Q")
    }
}
