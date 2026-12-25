import Foundation

/// Prism's entry point into the music search parsers. The request and the parsers are internal to
/// the package; this is the one public call Prism uses. Added to the vendored copy (see README-PRISM.md).
public enum PrismMusicSearch {
    /// Typed catalogue results for a YouTube Music search, in page order. Throws when the request fails.
    public static func items(query: String, filter: YouTubeMusicSearchFilter?) async throws -> [YouTubeMusicItem] {
        let page = try await InnerTubeClient(config: .music).musicSearchNode(query: query, filter: filter)
        var rows: [JSONNode] = []
        page.forEach(["musicShelfRenderer"]) { shelf, _ in
            rows += YouTubeMusicShelfParser.shelfItems(shelf)
            return true
        }
        return YouTubeMusicItemParser.items(in: rows)
    }
}
