import Foundation

/// Writes to the signed-in account on music.youtube.com: likes, dislikes, subscriptions and
/// playlist additions.
///
/// Every write goes through here, so it carries the same headers, account selection and client
/// context as the reads do. A write and a read therefore cannot disagree about who is signed in.
/// On failure the answer is Google's own sentence, never a bare status code.
enum YouTubeWrite {
    private static let base = "https://music.youtube.com/youtubei/v1/"

    struct Answer {
        let failure: String?
        let json: [String: Any]
    }

    /// True when a request would carry an identity: a device sign-in or a web sign-in.
    static func hasAccount() async -> Bool {
        let headers = await YouTubeAuth.headers()
        return !headers.isEmpty
    }

    /// POSTs one endpoint as the signed-in account. `extra` is the body without its context.
    static func send(_ path: String, body extra: [String: Any]) async -> Answer {
        let headers = await YouTubeAuth.headers()
        guard !headers.isEmpty else {
            return Answer(
                failure: "Sign in from Settings first. This change is saved to your account, and this device has no account.",
                json: [:]
            )
        }
        guard let url = URL(string: base + path + "?prettyPrint=false") else {
            return Answer(failure: "The request could not be built.", json: [:])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        // The same account selection the reads use, so a change lands on the account the
        // listener is looking at and not on the cookie jar's default identity.
        let scope = await AccountScope.load()
        if let page = scope?.pageId {
            request.setValue(page, forHTTPHeaderField: "X-Goog-PageId")
        }
        if let index = scope?.authUser, scope?.signedIn == true {
            request.setValue(index, forHTTPHeaderField: "X-Goog-AuthUser")
        }

        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": InnerTube.clientVersion,
            "hl": "en",
            "gl": "US",
        ]
        if let visitor = VisitorData.current {
            client["visitorData"] = visitor
        }
        var context: [String: Any] = ["client": client]
        if let sync = scope?.onBehalfOfUser {
            context["user"] = ["onBehalfOfUser": sync]
        }

        var body = extra
        body["context"] = context
        guard let encoded = try? JSONSerialization.data(withJSONObject: body) else {
            return Answer(failure: "The request could not be encoded.", json: [:])
        }
        request.httpBody = encoded

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return Answer(failure: error.localizedDescription, json: [:])
        }
        if let refusal = refusalSentence(data, response) {
            return Answer(failure: refusal, json: [:])
        }

        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        VisitorData.remember(from: object)
        return Answer(failure: nil, json: object)
    }

    /// Adds one song to a playlist on the account. nil when YouTube Music added it.
    static func addVideo(_ videoID: String, toPlaylist playlistID: String) async -> String? {
        // Playlist ids come from the library as `VL…`; the edit endpoint takes the bare id.
        let bare = playlistID.hasPrefix("VL") ? String(playlistID.dropFirst(2)) : playlistID
        let answer = await send("browse/edit_playlist", body: [
            "playlistId": bare,
            "actions": [["action": "ACTION_ADD_VIDEO", "addedVideoId": videoID]],
        ])
        if let failure = answer.failure { return failure }
        let status = answer.json["status"] as? String ?? ""
        return status.contains("SUCCEEDED") ? nil : "YouTube Music did not add the song."
    }

    /// Google's own sentence, out of Google's own error object. A status code alone has never
    /// told anyone what to do.
    private static func refusalSentence(_ data: Data, _ response: URLResponse) -> String? {
        guard let http = response as? HTTPURLResponse else { return "Google gave no answer." }
        if (200..<300).contains(http.statusCode) { return nil }

        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let error = object["error"] as? [String: Any] {
            if let message = error["message"] as? String, !message.isEmpty { return message }
            if let errors = error["errors"] as? [[String: Any]],
               let message = errors.first?["message"] as? String,
               !message.isEmpty {
                return message
            }
        }
        return "YouTube Music refused the request (HTTP \(http.statusCode))."
    }
}

/// Likes and dislikes on the account, and reading back the ones YouTube Music already holds.
enum YouTubeLikes {
    /// nil when YouTube Music took the rating.
    static func push(_ status: LikeStatus, videoID: String) async -> String? {
        let path: String
        switch status {
        case .like: path = "like/like"
        case .dislike: path = "like/dislike"
        case .indifferent: path = "like/removelike"
        }
        let answer = await YouTubeWrite.send(path, body: ["target": ["videoId": videoID]])
        return answer.failure
    }

    /// Every rating an answer states, keyed by video id. A like button names its own target; a
    /// button without one takes the video of the list row it sits in.
    /// `defaultVideo` names the video an answer is about when a like button sits outside any list row:
    /// the song that is playing, on the radio answer. Its own button then still counts.
    static func votes(in root: Any, defaultVideo: String? = nil) -> [String: LikeStatus] {
        var found: [String: LikeStatus] = [:]

        func visit(_ node: Any, row: String?) {
            if let dictionary = node as? [String: Any] {
                if let button = dictionary["likeButtonRenderer"] as? [String: Any],
                   let rated = parseStatus(button["likeStatus"]) {
                    let target = (button["target"] as? [String: Any])?["videoId"] as? String
                    if let id = target ?? row, !id.isEmpty {
                        found[id] = rated
                    }
                }
                for (key, value) in dictionary {
                    var inner = row
                    if key == "musicResponsiveListItemRenderer" || key == "playlistPanelVideoRenderer" {
                        inner = firstVideoID(in: value) ?? row
                    }
                    visit(value, row: inner)
                }
            } else if let array = node as? [Any] {
                for item in array {
                    visit(item, row: row)
                }
            }
        }

        visit(root, row: defaultVideo)
        Trace.mark("likes: \(found.count) states, \(countKey("likeButtonRenderer", in: root)) like buttons, \(countKey("toggleButtonRenderer", in: root)) toggles")
        return found
    }

    /// How many times a key appears in an answer: a count for the log, so a page that carries like
    /// buttons this code does not read can be seen.
    private static func countKey(_ key: String, in node: Any) -> Int {
        if let dictionary = node as? [String: Any] {
            return dictionary.reduce(dictionary[key] == nil ? 0 : 1) { $0 + countKey(key, in: $1.value) }
        }
        if let array = node as? [Any] {
            return array.reduce(0) { $0 + countKey(key, in: $1) }
        }
        return 0
    }

    private static func parseStatus(_ value: Any?) -> LikeStatus? {
        switch value as? String {
        case "LIKE": return .like
        case "DISLIKE": return .dislike
        case "INDIFFERENT": return .indifferent
        default: return nil
        }
    }

    private static func firstVideoID(in node: Any) -> String? {
        if let dictionary = node as? [String: Any] {
            if let id = dictionary["videoId"] as? String, !id.isEmpty { return id }
            for value in dictionary.values {
                if let id = firstVideoID(in: value) { return id }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let id = firstVideoID(in: value) { return id }
            }
        }
        return nil
    }
}

/// Where a YouTube Music link for a song, album, playlist or artist points.
enum YouTubeLinks {
    static func watch(_ videoID: String) -> URL {
        URL(string: "https://music.youtube.com/watch?v=\(videoID)") ?? URL(string: "https://music.youtube.com")!
    }

    static func page(_ browseID: String) -> URL {
        if browseID.hasPrefix("VL") {
            let list = String(browseID.dropFirst(2))
            return URL(string: "https://music.youtube.com/playlist?list=\(list)") ?? URL(string: "https://music.youtube.com")!
        }
        if RemoteLink.isArtist(browseID) {
            return URL(string: "https://music.youtube.com/channel/\(browseID)") ?? URL(string: "https://music.youtube.com")!
        }
        return URL(string: "https://music.youtube.com/browse/\(browseID)") ?? URL(string: "https://music.youtube.com")!
    }
}
