import Foundation

/// Prism's entry point into the music search parsers. The request and the parsers are internal to
/// the package; this is the one public call Prism uses. Added to the vendored copy (see README-PRISM.md).
public enum PrismMusicSearch {
    /// Typed catalogue results for a YouTube Music search, in page order. Throws when the request fails.
    public static func items(query: String, filter: YouTubeMusicSearchFilter?) async throws -> [YouTubeMusicItem] {
        let page = try await InnerTubeClient(config: .music).musicSearchNode(query: query, filter: filter)
        var rows: [JSONNode] = []
        // The top result is a card shelf; the rest of each group is a music shelf. Both carry rows,
        // and reading only the plain shelf dropped the top result and, for some queries, every row.
        page.forEach(["musicShelfRenderer", "musicCardShelfRenderer"]) { shelf, _ in
            rows += YouTubeMusicShelfParser.shelfItems(shelf)
            return true
        }
        return YouTubeMusicItemParser.items(in: rows)
    }
}
