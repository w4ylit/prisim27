import Foundation

/// Prism's entry point into YouTube Music's Explore page. Added to the vendored copy (see README-PRISM.md).
public enum PrismMusicExplore {
    /// The Explore shelves, in page order. Throws when the request fails.
    public static func sections() async throws -> [YouTubeMusicExploreSection] {
        let page = try await InnerTubeClient(config: .music).browseNode(browseId: YouTubeMusicExploreParser.exploreBrowseId)
        return YouTubeMusicExploreParser.sections(in: page)
    }
}
