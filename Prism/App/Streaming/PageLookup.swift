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
           let items = try? await TubeBridge.rows(trimmed, kind: .artist, prismFilter: InnerTube.artistFilter),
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

        // The answer must be the record that was asked for. A search for a single's name is
        // answered with the album it sits on, which is how "Bottega" opened "Belvedere": the top
        // result is only taken when its title is the album's own title.
        var id: String?
        if let top = try? await YouTubeTop.result(for: album),
           let browseID = top.browseID,
           browseID.hasPrefix("MPRE"),
           sameTitle(top.title, album) {
            id = browseID
        }
        if id == nil,
           let items = try? await TubeBridge.rows(query, kind: .album, prismFilter: InnerTube.albumFilter),
           let first = items.first(where: { $0.kind == .album && sameTitle($0.title, album) })?.browseID {
            id = first
        }
        if let id { remember(id, for: key) }
        return id
    }

    /// A link to an album page is used only when that page is titled as the album is. A link can
    /// come from the wrong record (a single's row can point at another album), so the page's own
    /// title is checked before it is trusted. Returns nil when it does not match.
    static func verifiedAlbum(_ browseID: String, album: String) async -> String? {
        guard browseID.hasPrefix("MPRE") else { return nil }
        guard let page = try? await YTMusicHome.collection(browseID: browseID) else {
            Trace.mark("verify \(browseID) failed: page did not load")
            return nil
        }
        guard let header = page.header else {
            Trace.mark("verify \(browseID) failed: page has no header")
            return nil
        }
        guard sameTitle(header.title, album) else {
            Trace.mark("verify \(browseID) failed: title '\(header.title)' is not '\(album)'")
            return nil
        }
        return browseID
    }

    /// Two titles name the same record: equal once case, accents and punctuation are set aside, or
    /// one contains the other ("Bottega" and "Bottega (Radio Edit)"). Nothing looser.
    static func sameTitle(_ found: String, _ asked: String) -> Bool {
        let a = normalised(found)
        let b = normalised(asked)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.contains(b) || b.contains(a)
    }

    private static func normalised(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    private static func remembered(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return answers[key]
    }

    private static func remember(_ id: String, for key: String) {
        lock.lock(); answers[key] = id; lock.unlock()
    }
}
