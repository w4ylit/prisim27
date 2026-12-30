import Foundation

/// Reports plays to the signed-in account's YouTube Music history, the way the web player does.
///
/// Port of the idea in BitChord-iOS's `PlaybackHistoryTracker` (GPL-3.0). Three kinds of ping make
/// one play:
///  - the playback ping, when the track becomes audible. This creates the history entry;
///  - the ad-tracking ping, a few seconds in;
///  - watch-time pings as the song plays on, and a final one when it ends or the next track starts.
/// Without watch time YouTube reads the entry as a skip, so the final ping always carries the
/// real position. The video is identified by its YouTube id: a track's own id if it has one, else
/// the id in its YouTube cover URL. A track with neither is not reported.
///
/// Best-effort: nothing here may affect playback. Failures go to the trace only.
@MainActor
final class PlayHistory {
    static let shared = PlayHistory()

    /// One play, from the moment its tracking ping was accepted until the next track starts.
    private final class Play {
        let videoID: String
        let cpn: String
        let playback: URL
        let watchtime: URL?
        let atr: URL?
        let atrAfter: Int
        var atrSent = false
        /// Seconds already covered by a watch-time ping.
        var reported = 0
        /// Last position seen while the song was playing.
        var position: TimeInterval = 0

        init(videoID: String, cpn: String, tracking: Tracking) {
            self.videoID = videoID
            self.cpn = cpn
            playback = tracking.playback
            watchtime = tracking.watchtime
            atr = tracking.atr
            atrAfter = tracking.atrAfter
        }
    }

    struct Tracking {
        let playback: URL
        let watchtime: URL?
        let atr: URL?
        let atrAfter: Int
    }

    /// Report watch time once this much new audio has played.
    private static let reportInterval = 30

    private var play: Play?
    /// The video the current play is for. A second start for the same video (a placeholder that
    /// resolves to the real track) must not register a second entry or split the watch time.
    private var activeVideoID: String?
    /// Bumped each time a new track starts, so an older open that finishes late is dropped.
    private var generation = 0
    private var clock: (() -> (position: TimeInterval, playing: Bool))?
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Called when a track becomes the current one. `clock` reads the player's position and state.
    func trackStarted(videoID: String?, clock: @escaping () -> (position: TimeInterval, playing: Bool)) {
        if let videoID, videoID == activeVideoID {
            self.clock = clock
            return
        }
        endPlay()
        activeVideoID = videoID
        generation += 1
        self.clock = clock
        // Signed in means either the web sign-in or the device sign-in. Checking only the device
        // sign-in left a web sign-in with no history at all, and nothing said so.
        let signedIn = YouTubeSession.shared.isSignedIn || YouTubeAuth.isSignedIn
        guard let videoID, !videoID.isEmpty, signedIn else {
            Trace.mark("history: skipped (signed in: \(signedIn), video id: \(videoID == nil ? "none" : "yes"))")
            return
        }
        let current = generation
        Task { await self.open(videoID: videoID, generation: current) }
    }

    /// The YouTube id for a track: its own, else the id in its YouTube cover URL (`/vi/<id>/`).
    nonisolated static func videoID(for track: Track) -> String? {
        if let id = track.videoID, !id.isEmpty { return id }
        guard let url = track.youTubeArtwork else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(where: { $0 == "vi" || $0 == "vi_webp" }),
              parts.indices.contains(index + 1) else { return nil }
        let id = parts[index + 1]
        return id.count == 11 ? id : nil
    }

    // MARK: - Opening a play

    private func open(videoID: String, generation current: Int) async {
        guard let sts = await PlayerTimestamp.current() else {
            Trace.mark("history: no player timestamp for \(videoID)")
            return
        }
        guard let tracking = await Self.fetchTracking(videoID: videoID, signatureTimestamp: sts) else {
            Trace.mark("history: no tracking for \(videoID)")
            return
        }
        // A track change while the request was in flight: this play is no longer audible.
        guard current == generation else { return }

        let cpn = Self.newCpn()
        let status = await Self.sendStats(tracking.playback, cpn: cpn, extras: [])
        guard current == generation else { return }
        play = Play(videoID: videoID, cpn: cpn, tracking: tracking)
        // Whether the entry was made as the signed-in account, or as the default identity.
        let asAccount = await AccountScope.load()?.onBehalfOfUser != nil
        Trace.mark("history: \(videoID) registered (HTTP \(status), as account: \(asAccount))")
    }

    // MARK: - Watching a play

    private func tick() {
        guard let play, let clock else { return }
        let (position, playing) = clock()
        guard playing else { return }
        play.position = max(play.position, position)
        let seconds = Int(play.position)

        if !play.atrSent, seconds >= play.atrAfter {
            play.atrSent = true
            if let atr = play.atr {
                let cpn = play.cpn
                Task { _ = await Self.sendAtr(atr, cpn: cpn) }
            }
        }
        if seconds - play.reported >= Self.reportInterval {
            report(play, seconds: seconds, final: false)
        }
    }

    /// Ends the current play. Its final watch time is what makes it a listen, not a skip.
    private func endPlay() {
        guard let play else { return }
        self.play = nil
        let seconds = Int(play.position)
        if seconds > play.reported {
            report(play, seconds: seconds, final: true)
        }
    }

    private func report(_ play: Play, seconds: Int, final: Bool) {
        guard let url = play.watchtime else { return }
        play.reported = max(play.reported, seconds)
        var extras = [
            URLQueryItem(name: "st", value: "0"),
            URLQueryItem(name: "et", value: String(seconds)),
            URLQueryItem(name: "cmt", value: String(seconds)),
            URLQueryItem(name: "state", value: final ? "paused" : "playing"),
        ]
        if final { extras.append(URLQueryItem(name: "final", value: "1")) }
        let cpn = play.cpn
        let id = play.videoID
        Task {
            let status = await Self.sendStats(url, cpn: cpn, extras: extras)
            Trace.mark("history: watch \(seconds)s for \(id)\(final ? " (final)" : "") (HTTP \(status))")
        }
    }

    // MARK: - Requests

    /// The player response, read with the session, only for its tracking block.
    private static func fetchTracking(videoID: String, signatureTimestamp: Int) async -> Tracking? {
        var components = URLComponents(string: "https://music.youtube.com/youtubei/v1/player")!
        components.queryItems = [
            URLQueryItem(name: "prettyPrint", value: "false"),
            URLQueryItem(name: "hl", value: "en"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyCommonHeaders(&request)
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": InnerTube.clientVersion,
            "hl": "en",
            "gl": "US",
        ]
        if let visitor = VisitorData.current { client["visitorData"] = visitor }
        var user: [String: Any] = ["lockedSafetyMode": false]
        let scope = await AccountScope.load()
        if let sync = scope?.onBehalfOfUser { user["onBehalfOfUser"] = sync }
        if let page = scope?.pageId { request.setValue(page, forHTTPHeaderField: "X-Goog-PageId") }
        var body: [String: Any] = [
            "context": [
                "client": client,
                "user": user,
                "request": ["useSsl": true],
            ],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true,
            "playbackContext": [
                "contentPlaybackContext": [
                    "html5Preference": "HTML5_PREF_WANTS",
                    "referer": "https://music.youtube.com/watch?v=\(videoID)",
                    "signatureTimestamp": signatureTimestamp,
                ],
            ],
        ]
        // The web client's player answer leaves out the tracking block unless the request carries a
        // PO token, the same as the audio requests do. Without a token the play is never recorded.
        if let token = try? await PoToken.token(for: videoID) {
            body["serviceIntegrityDimensions"] = ["poToken": token]
        } else {
            Trace.mark("history: no PO token for \(videoID)")
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = data

        guard let reply = try? await URLSession.shared.data(for: request) else {
            Trace.mark("history: player request failed for \(videoID)")
            return nil
        }
        let code = (reply.1 as? HTTPURLResponse)?.statusCode ?? -1
        let json = (try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any]) ?? [:]
        let playable = (json["playabilityStatus"] as? [String: Any])?["status"] as? String ?? "none"
        guard (200..<300).contains(code),
              let tracking = json["playbackTracking"] as? [String: Any],
              let playback = baseURL(tracking["videostatsPlaybackUrl"])
        else {
            // The reason YouTube gave, so the diagnostics log says what went wrong.
            Trace.mark("history: player HTTP \(code), playability \(playable), tracking \(json["playbackTracking"] == nil ? "absent" : "present") for \(videoID)")
            return nil
        }

        let atrNode = tracking["atrUrl"] as? [String: Any]
        let after = (atrNode?["elapsedMediaTimeSeconds"] as? Int) ?? 5
        return Tracking(
            playback: playback,
            watchtime: baseURL(tracking["videostatsWatchtimeUrl"]),
            atr: baseURL(atrNode),
            atrAfter: after
        )
    }

    private static func baseURL(_ node: Any?) -> URL? {
        guard let dict = node as? [String: Any], let text = dict["baseUrl"] as? String else { return nil }
        return URL(string: text)
    }

    /// One stats ping. The base URL from the player response already carries its own parameters.
    private static func sendStats(_ base: URL, cpn: String, extras: [URLQueryItem]) async -> Int {
        var items = [
            URLQueryItem(name: "ver", value: "2"),
            URLQueryItem(name: "c", value: "WEB_REMIX"),
            URLQueryItem(name: "cver", value: InnerTube.clientVersion),
            URLQueryItem(name: "cpn", value: cpn),
            URLQueryItem(name: "cplayer", value: "UNIPLAYER"),
            URLQueryItem(name: "hl", value: "en_US"),
            URLQueryItem(name: "cr", value: "US"),
        ]
        items += extras
        guard let url = appending(items, to: base) else { return -1 }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        applyCommonHeaders(&request)
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let reply = try? await URLSession.shared.data(for: request) else { return -1 }
        return (reply.1 as? HTTPURLResponse)?.statusCode ?? -1
    }

    /// The ad-tracking ping. Its base URL carries its own `cpn`-free parameters, so it is sent as-is
    /// with only the nonce added.
    private static func sendAtr(_ base: URL, cpn: String) async -> Int {
        guard let url = appending([URLQueryItem(name: "cpn", value: cpn)], to: base) else { return -1 }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        applyCommonHeaders(&request)
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let reply = try? await URLSession.shared.data(for: request) else { return -1 }
        return (reply.1 as? HTTPURLResponse)?.statusCode ?? -1
    }

    private static func applyCommonHeaders(_ request: inout URLRequest) {
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue(PlayerTimestamp.userAgent, forHTTPHeaderField: "User-Agent")
        if let visitor = VisitorData.current { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
    }

    /// `base` with `items` appended, keeping any parameters it already has.
    private static func appending(_ items: [URLQueryItem], to base: URL) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = (components.queryItems ?? []) + items
        return components.url
    }

    private static func newCpn() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String((0..<16).map { _ in alphabet.randomElement()! })
    }
}

/// The player's `signatureTimestamp`, read from the current player script. The tracking request is
/// answered `UNPLAYABLE` without a current one, so it is fetched once every few hours.
enum PlayerTimestamp {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

    private static var cached: (value: Int, at: Date)?
    private static let lifetime: TimeInterval = 6 * 3600

    static func current() async -> Int? {
        if let cached, Date().timeIntervalSince(cached.at) < lifetime { return cached.value }
        // The current player is named by the iframe loader, or by the music site's home page when
        // the loader does not name it. Each step says what it found, so a failure is visible.
        var hash: String?
        for source in ["https://www.youtube.com/iframe_api", "https://music.youtube.com/", "https://www.youtube.com/watch?v=jNQXAC9IVRw"] {
            guard let body = await tryText(source) else { continue }
            if let found = firstMatch(#"/s/player/([a-zA-Z0-9_-]{8})/"#, in: body) {
                hash = found
                break
            }
            Trace.mark("timestamp: no player in \(source)")
        }
        guard let hash else { return nil }

        guard let script = await tryText("https://www.youtube.com/s/player/\(hash)/player_ias.vflset/en_US/base.js") else {
            return nil
        }
        let value = firstMatch(#"signatureTimestamp:(\d+)"#, in: script).flatMap(Int.init)
            ?? firstMatch(#"[,{]sts:(\d+)"#, in: script).flatMap(Int.init)
        guard let value else {
            Trace.mark("timestamp: player \(hash) has no signatureTimestamp")
            return nil
        }
        cached = (value, Date())
        Trace.mark("timestamp: \(value) from player \(hash)")
        return value
    }

    private static func tryText(_ urlString: String) async -> String? {
        do {
            return try await text(urlString)
        } catch {
            Trace.mark("timestamp: \(urlString.prefix(40)) failed: \(error.localizedDescription.prefix(50))")
            return nil
        }
    }

    private static func text(_ urlString: String) async throws -> String {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        // Outside the EU-consent gate: without this cookie a visitor from Europe gets the consent page,
        // which names no player, and the timestamp is never found.
        request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }
}
