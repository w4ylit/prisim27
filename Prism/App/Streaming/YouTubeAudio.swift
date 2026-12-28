import Foundation

/// Audio for a track JioSaavn does not have.
///
/// The catalogue is YouTube Music. JioSaavn serves most of it, but not all —
/// regional releases, new singles, covers and uploads simply are not there. When
/// the scraper comes up empty, the same service that named the track can hand out
/// the audio, so the fallback is not a different catalogue but the original one.
///
/// Deliberate limits, because the alternative is guessing:
///
/// - A format that offers only `signatureCipher` is **skipped**, not deciphered.
///   Solving that transform is a JavaScript engine and a maintenance burden; a
///   client that returns a plain `url` is cheaper and honest about what it is.
///   **This rule covers this fallback only.** BitChord's resolver runs first
///   (`BitChordYouTube`), and it deciphers through its own cipher tier, as the
///   owner asked, so that playback works.
/// - No PO token is requested. Without one the CDN may cap the bitrate, which is
///   audibly reduced but correct audio — and far better than silence for a song
///   nothing else serves. `docs/STREAMING.md` records the trade.
/// - Only `audio/mp4` is accepted. The engine opens MP4/M4A natively; a WebM
///   container would need another demuxer, and quietly playing nothing while
///   claiming success is the failure mode worth avoiding.
enum YouTubeAudio {
    struct Format {
        let url: URL
        let itag: Int
        let mimeType: String
        let bitrateKbps: Int
        /// Which client answered. A refused download asks again **starting after this one**,
        /// because asking the same client the same question twice is how a retry does nothing.
        let client: String
        /// The User-Agent that client was asked with. The download sends the same one: the
        /// address was minted for that request, and asking for it as a different client is a
        /// second, unrelated request that the service is free to refuse.
        let userAgent: String
    }

    /// A client, as the player endpoint wants it.
    private struct Client {
        let name: String
        let version: String
        let userAgent: String
        let extra: [String: Any]
        /// `music.youtube.com` for the web-music shape, `www.youtube.com` for the rest. The TV
        /// and embed shapes are not web-music clients and answer better on the plain host.
        var host: String = "https://music.youtube.com"
    }

    /// Clients tried in order. Each returns a different shape of answer, and what one refuses
    /// another may hand over without ceremony. The phone and web shapes first — they name the
    /// album correctly — and the TV, mobile-web and Android shapes after them as the fallback.
    private static let clients: [Client] = [
        Client(
            name: "ANDROID_VR",
            version: "1.60.19",
            userAgent: "com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1) gzip",
            extra: [
                "deviceMake": "Oculus",
                "deviceModel": "Quest 3",
                "androidSdkVersion": 32,
                "osName": "Android",
                "osVersion": "12",
            ]
        ),
        Client(
            name: "IOS",
            version: "19.45.4",
            userAgent: "com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X;)",
            extra: [
                "deviceMake": "Apple",
                "deviceModel": "iPhone16,2",
                "osName": "iPhone",
                "osVersion": "18.1.0.22B83",
            ]
        ),
        Client(
            name: "WEB_REMIX",
            version: "1.20240101.00.00",
            userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36",
            extra: [:]
        ),
        // The shapes below are the fallback proper. A TV or embedded client is not asked to
        // prove itself the way the web one is, and an embedded one has been handing out plain
        // audio URLs long after the phone clients started demanding a token.
        Client(
            name: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
            version: "2.0",
            userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36",
            extra: [
                "clientScreen": "EMBED",
                "thirdParty": ["embedUrl": "https://www.youtube.com/"],
            ],
            host: "https://www.youtube.com"
        ),
        Client(
            name: "MWEB",
            version: "2.20240101.01.00",
            userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            extra: [:],
            host: "https://www.youtube.com"
        ),
        Client(
            name: "ANDROID",
            version: "19.44.38",
            userAgent: "com.google.android.youtube/19.44.38 (Linux; U; Android 14; en_US) gzip",
            extra: [
                "deviceMake": "Google",
                "deviceModel": "Pixel 8",
                "androidSdkVersion": 34,
                "osName": "Android",
                "osVersion": "14",
            ]
        ),
    ]

    /// The current client versions, from the same library Metrolist uses. The default list above
    /// is the old one; the modes after "default" ask with these.
    private static let refreshedVersions: [(name: String, old: String, new: String)] = [
        ("WEB_REMIX", "1.20240101.00.00", "1.20260707.12.00"),
        ("MWEB", "2.20240101.01.00", "2.20260708.05.00"),
        ("IOS", "19.45.4", "21.26.4"),
        ("ANDROID", "19.44.38", "21.26.364"),
        ("ANDROID_VR", "1.60.19", "1.65.10"),
    ]

    /// The clients in the order and version the Dev Settings mode asks for, so a different one can
    /// be tried without a new build. "default" is the list above, unchanged.
    private static var ordering: [Client] {
        guard DevOptions.shared.audioClientOrder != "default" else { return clients }
        return clients.map { client in
            guard let entry = refreshedVersions.first(where: { $0.name == client.name }) else { return client }
            return Client(
                name: client.name,
                version: entry.new,
                userAgent: client.userAgent.replacingOccurrences(of: entry.old, with: entry.new),
                extra: client.extra,
                host: client.host
            )
        }
    }

    /// The clients whose player request carries a PO token, for the Dev Settings mode.
    private static var tokenClients: Set<String> {
        switch DevOptions.shared.audioClientOrder {
        case "potoken": return ["WEB_REMIX", "MWEB"]
        case "metrolist": return Set(clients.map(\.name))
        default: return []
        }
    }

    /// The audio for a video.
    ///
    /// `after:` is the retry: when a resolved address is refused partway through — which is
    /// what happens when YouTube binds a URL to a session and an address family, or to a client
    /// it has since decided to distrust — the same question is asked again starting from the
    /// *next* client. The reference app this app is measured against does the same thing with a
    /// JavaScript engine and a `fresh` counter; this is the same idea without the engine.
    static func audioURL(videoID: String, after clientName: String? = nil) async throws -> Format {
        guard !videoID.isEmpty else { throw YouTubeAudioError.unplayable("no video id") }
        var lastReason = "no client answered"

        let source = ordering
        let ordered: [Client]
        if let clientName, let index = source.firstIndex(where: { $0.name == clientName }) {
            ordered = Array(source[(index + 1)...]) + Array(source[...index])
        } else {
            ordered = source
        }

        for client in ordered {
            do {
                let format = try await ask(client: client, videoID: videoID)
                Trace.mark("yt.audio \(client.name) itag \(format.itag) \(format.bitrateKbps)k")
                return format
            } catch {
                lastReason = error.localizedDescription
                Trace.mark("yt.audio \(client.name) refused: \(lastReason.prefix(40))")
            }
        }
        throw YouTubeAudioError.unplayable(lastReason)
    }

    private static func ask(client: Client, videoID: String) async throws -> Format {
        var request = URLRequest(url: URL(string: client.host + "/youtubei/v1/player?key=\(InnerTube.apiKey)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.host, forHTTPHeaderField: "Origin")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var clientFields: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": "en",
            "gl": "US",
        ]
        // The visitor id, if one has been issued: the player treats a request
        // without it as a different machine from the one browsing.
        if let visitor = VisitorData.current { clientFields["visitorData"] = visitor }
        for (key, value) in client.extra { clientFields[key] = value }

        var body: [String: Any] = [
            "context": ["client": clientFields],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ]
        // A PO token, for the modes that send one. A token that cannot be minted leaves the
        // request as it was, and the refusal that follows says what YouTube made of it.
        var poToken: String?
        if tokenClients.contains(client.name) {
            do {
                let token = try await PoToken.token(for: videoID)
                poToken = token
                body["serviceIntegrityDimensions"] = ["poToken": token]
            } catch {
                Trace.mark("po token skipped for \(client.name): \(error.localizedDescription.prefix(60))")
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw YouTubeAudioError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YouTubeAudioError.malformed
        }
        VisitorData.remember(from: json)
        if let status = playability(in: json), status != "OK" {
            let reason = (json["playabilityStatus"] as? [String: Any])?["reason"] as? String ?? status
            throw YouTubeAudioError.unplayable(reason)
        }
        if let format = bestAudio(in: json, client: client.name, userAgent: client.userAgent) {
            guard let poToken else { return format }
            return Format(
                url: PoToken.withToken(format.url, poToken),
                itag: format.itag,
                mimeType: format.mimeType,
                bitrateKbps: format.bitrateKbps,
                client: format.client,
                userAgent: format.userAgent
            )
        }
        // No plain MP4 offer, but an HLS playlist: its audio is taken out of the segments.
        if let manifest = hlsManifest(in: json) {
            return Format(
                url: manifest,
                itag: 0,
                mimeType: hlsMimeType,
                bitrateKbps: 0,
                client: client.name,
                userAgent: client.userAgent
            )
        }
        throw YouTubeAudioError.unplayable("no m4a audio offer")
    }

    static let hlsMimeType = "application/x-mpegURL"

    /// The HLS playlist the answer names, when it names one.
    static func hlsManifest(in json: [String: Any]) -> URL? {
        guard let streaming = json["streamingData"] as? [String: Any],
              let text = streaming["hlsManifestUrl"] as? String
        else { return nil }
        return URL(string: text)
    }

    // MARK: - Parsing (pure, and tested)

    static func playability(in json: [String: Any]) -> String? {
        (json["playabilityStatus"] as? [String: Any])?["status"] as? String
    }

    /// The best playable MP4 audio offer, or nil.
    ///
    /// Plain `url` entries only: an entry carrying `signatureCipher` (or `cipher`)
    /// needs the transform this deliberately does not implement, so it is passed
    /// over rather than guessed at.
    static func bestAudio(in json: [String: Any], client: String = "", userAgent: String = "") -> Format? {
        guard let streaming = json["streamingData"] as? [String: Any] else { return nil }
        var offers: [[String: Any]] = []
        for key in ["adaptiveFormats", "formats"] {
            if let list = streaming[key] as? [[String: Any]] { offers.append(contentsOf: list) }
        }

        let mp4 = offers.filter { offer in
            (offer["mimeType"] as? String)?.hasPrefix("audio/mp4") == true
        }
        // A video with several audio languages marks one track as the default — the original.
        // The dubs are offered too, and at a higher bitrate they would win on bitrate alone, so
        // when the answer says which track is the default, only that track is a candidate. An
        // answer that says nothing about tracks keeps every offer, as before.
        let defaults = mp4.filter { offer in
            ((offer["audioTrack"] as? [String: Any])?["audioIsDefault"] as? Bool) == true
        }
        let pool = defaults.isEmpty ? mp4 : defaults

        var best: Format?
        for offer in pool {
            guard let mime = offer["mimeType"] as? String else { continue }
            guard let urlString = offer["url"] as? String,
                  let url = URL(string: urlString)
            else { continue }

            let kbps = ((offer["bitrate"] as? Int) ?? 0) / 1000
            let itag = (offer["itag"] as? Int) ?? 0
            let candidate = Format(
                url: url,
                itag: itag,
                mimeType: mime,
                bitrateKbps: kbps,
                client: client,
                userAgent: userAgent
            )
            if best == nil || candidate.bitrateKbps > (best?.bitrateKbps ?? -1) {
                best = candidate
            }
        }
        return best
    }
}

enum YouTubeAudioError: LocalizedError {
    case http(Int)
    case malformed
    case unplayable(String)

    var errorDescription: String? {
        switch self {
        case .http(let code): return "YouTube Music answered \(code)"
        case .malformed: return "YouTube Music sent something unreadable"
        case .unplayable(let reason): return reason
        }
    }
}
