import Foundation

/// Where a song's cover comes from: the matching JioSaavn catalogue entry, or YouTube Music's
/// own picture. Chosen in Settings, and read by everything that downloads a cover.
enum ArtworkSource: String, CaseIterable, Identifiable {
    case jioSaavn
    case youTube

    static let storageKey = "prism.artworkSource.v1"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jioSaavn: return "JioSaavn"
        case .youTube: return "YouTube Music"
        }
    }

    /// The setting as it is stored. YouTube Music is the default: it is what the app has always used.
    static var current: ArtworkSource {
        ArtworkSource(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .youTube
    }

    /// The cover this source offers for a song. JioSaavn is matched by the same matcher the
    /// playback path uses. When there is no confident match, the YouTube Music picture stands in,
    /// so a song never loses its cover.
    func coverURL(for remote: RemoteTrack) async -> URL? {
        switch self {
        case .youTube:
            return await TopicArtwork.url(title: remote.title, artist: remote.artist, fallback: remote.artworkURL)
        case .jioSaavn:
            if let song = await SourceMatcher.bestMatch(for: remote), let url = song.artworkURL {
                return url
            }
            return await TopicArtwork.url(title: remote.title, artist: remote.artist, fallback: remote.artworkURL)
        }
    }
}
