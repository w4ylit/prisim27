import Foundation

/// Finding the page behind a name.
///
/// The player knows a track's artist and album as text, not as ids — a local file has no ids
/// at all, and a catalogue row's ids were never kept. So a tap asks YouTube Music the
/// question a person would have typed, and the answer is remembered for the session: the
/// same artist tapped twice is one request.
enum PageLookup {
    private static let lock = NSLock()
    /// Only things that were found. A miss is not remembered: a network that was down when
    /// the page was asked for must not kill the link for the rest of the session.
    private static var answers: [String: String] = [:]

    static func artistID(named name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 1 else { return nil }
        let key = "artist:" + trimmed.lowercased()
        if let remembered = remembered(key) { return remembered }

        var id: String?
        if let top = try? await YouTubeTop.result(for: trimmed),
           let browseID = top.browseID,
           RemoteLink.isArtist(browseID) {
            id = browseID
        }
        if id == nil,
           let items = try? await InnerTube.searchItems(trimmed, filter: InnerTube.artistFilter),
           let first = items.first(where: { $0.kind == .artist })?.browseID {
            id = first
        }
        if let id { remember(id, for: key) }
        return id
    }

    static func albumID(artist: String, album: String) async -> String? {
        let query = [artist, album]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard query.count > 1 else { return nil }
        let key = "album:" + query.lowercased()
        if let remembered = remembered(key) { return remembered }

        var id: String?
        if let top = try? await YouTubeTop.result(for: query),
           let browseID = top.browseID,
           browseID.hasPrefix("MPRE") {
            id = browseID
        }
        if id == nil,
           let items = try? await InnerTube.searchItems(query, filter: InnerTube.albumFilter),
           let first = items.first(where: { $0.kind == .album })?.browseID {
            id = first
        }
        if let id { remember(id, for: key) }
        return id
    }

    private static func remembered(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return answers[key]
    }

    private static func remember(_ id: String, for key: String) {
        lock.lock(); answers[key] = id; lock.unlock()
    }
}
