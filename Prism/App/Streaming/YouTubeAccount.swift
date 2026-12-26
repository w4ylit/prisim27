import Foundation

/// One album, playlist or artist from the signed-in account.
struct AccountCollection: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
}

/// The signed-in account's own pages: liked songs, albums, playlists, artists,
/// history.
///
/// These are the same browse endpoint Home uses — only the ids differ, and every
/// one of them answers anonymously with an empty page, which is why this whole
/// file is gated on being signed in.
enum AccountError: LocalizedError {
    case signedOut

    var errorDescription: String? {
        "YouTube Music answered with a sign-in prompt, so this session is not signed in. Sign out and back in from Settings."
    }
}

enum YouTubeAccount {
    enum Page: String, CaseIterable, Identifiable {
        case songs, albums, playlists, artists, history

        var id: String { rawValue }

        var title: String {
            switch self {
            case .songs: return "Songs"
            case .albums: return "Albums"
            case .playlists: return "Playlists"
            case .artists: return "Artists"
            case .history: return "History"
            }
        }

        /// YouTube Music's own browse ids. They are stable strings rather than
        /// ids from a previous response, so there is nothing to discover first.
        var browseID: String {
            switch self {
            case .songs: return "FEmusic_liked_videos"
            case .albums: return "FEmusic_liked_albums"
            case .playlists: return "FEmusic_liked_playlists"
            case .artists: return "FEmusic_library_corpus_track_artists"
            case .history: return "FEmusic_history"
            }
        }

        var isTracks: Bool {
            self == .songs || self == .history
        }
    }

    // MARK: - Requests

    static func tracks(_ page: Page) async throws -> [RemoteTrack] {
        if let cached = AccountStore.shared.tracks(page.rawValue) { return cached }
        let json = try await browse(page.browseID)
        let found = InnerTube.parseTrackRenders(in: json)
        Trace.mark("account.\(page.rawValue) \(found.count)")
        if found.isEmpty, isSignInWall(json) { throw AccountError.signedOut }
        if !found.isEmpty { AccountStore.shared.remember(found, for: page.rawValue) }
        // Every song on the liked page is liked on the account, whatever the rows say.
        if page == .songs, !found.isEmpty {
            TrackRatings.adopt(Dictionary(found.map { ($0.id, LikeStatus.like) }, uniquingKeysWith: { first, _ in first }))
        }
        return found
    }

    static func collections(_ page: Page) async throws -> [AccountCollection] {
        if let cached = AccountStore.shared.collections(page.rawValue) { return cached }
        let json = try await browse(page.browseID)
        let found = AccountStore.parseCollections(in: json)
        Trace.mark("account.\(page.rawValue) \(found.count)")
        if found.isEmpty, isSignInWall(json) { throw AccountError.signedOut }
        if !found.isEmpty { AccountStore.shared.remember(found, for: page.rawValue) }
        return found
    }

    /// YouTube Music answers an unauthenticated library request with a page that
    /// offers to sign you in rather than with an error. That difference is the
    /// whole diagnosis, so it is looked for explicitly.
    static func isSignInWall(_ json: [String: Any]) -> Bool {
        var found = false
        func walk(_ node: Any) {
            guard !found else { return }
            if let dictionary = node as? [String: Any] {
                if dictionary["signinEndpoint"] != nil || dictionary["musicLoginButtonRenderer"] != nil {
                    found = true
                    return
                }
                for value in dictionary.values { walk(value) }
                if found { return }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return found
    }

    /// Asking as whoever is signed in. Without a session this answers 401, and
    /// that is the honest outcome — the screens say so instead of showing blanks.
    private static func browse(_ browseID: String) async throws -> [String: Any] {
        try await browse(extra: ["browseId": browseID])
    }

    /// One browse request. `extra` is `browseId` for a page, or `continuation` for the next part of one.
    static func browse(extra: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://music.youtube.com/youtubei/v1/browse?key=\(InnerTube.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 20
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": InnerTube.clientVersion,
                    "hl": "en",
                    "gl": "US",
                ].merging(VisitorData.current.flatMap { ["visitorData": $0] } ?? [:]) { given, _ in given },
            ],
        ]
        for (key, value) in extra { body[key] = value }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw InnerTubeError.http(-1) }
        guard (200..<300).contains(http.statusCode) else { throw InnerTubeError.http(http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.malformed
        }
        VisitorData.remember(from: json)
        return json
    }
}

/// The account pages, remembered per tab for ten minutes.
///
/// A tab you have already opened is free to return to, which matters here more
/// than anywhere else in the app: these responses are large and the listener will
/// move between tabs while looking for something.
final class AccountStore {
    static let shared = AccountStore()

    private let lock = NSLock()
    private let lifetime: TimeInterval = 600
    private var trackEntries: [String: (tracks: [RemoteTrack], at: Date)] = [:]
    private var collectionEntries: [String: (items: [AccountCollection], at: Date)] = [:]

    private init() {}

    func tracks(_ key: String) -> [RemoteTrack]? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = trackEntries[key], Date().timeIntervalSince(entry.at) < lifetime else { return nil }
        return entry.tracks
    }

    func remember(_ tracks: [RemoteTrack], for key: String) {
        lock.lock(); defer { lock.unlock() }
        trackEntries[key] = (tracks, Date())
    }

    func collections(_ key: String) -> [AccountCollection]? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = collectionEntries[key], Date().timeIntervalSince(entry.at) < lifetime else { return nil }
        return entry.items
    }

    func remember(_ items: [AccountCollection], for key: String) {
        lock.lock(); defer { lock.unlock() }
        collectionEntries[key] = (items, Date())
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        trackEntries.removeAll()
        collectionEntries.removeAll()
    }

    // MARK: - Parsing

    /// Every card on the page, in order. Albums, playlists and artists all arrive
    /// as two-row items, so one walk covers all three; songs and history arrive as
    /// responsive list items and are handled by `InnerTube`.
    static func parseCollections(in json: [String: Any]) -> [AccountCollection] {
        var found: [AccountCollection] = []
        var seen = Set<String>()

        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let render = dictionary["musicTwoRowItemRenderer"] as? [String: Any],
                   let item = YTMusicHome.twoRowItem(from: render),
                   let browseID = item.browseID,
                   !seen.contains(browseID) {
                    seen.insert(browseID)
                    found.append(AccountCollection(
                        id: browseID,
                        title: item.title,
                        subtitle: item.subtitle,
                        artworkURL: item.artworkURL
                    ))
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        return found
    }
}
