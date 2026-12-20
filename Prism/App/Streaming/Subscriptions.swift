import Foundation

/// The one place the app writes to the account instead of reading from it.
///
/// Three versions, and each one taught the same lesson: **which identity is asking**. The
/// first posted to YouTube's private `subscription/subscribe` endpoint with a body guessed
/// from the web client's shape, and Google answered `INVALID_ARGUMENT`. The second used the
/// documented Data API, which is the right API for a bearer token and the wrong one for the
/// only identity this app usually has — a YouTube Music web session, whose credentials are
/// `SAPISIDHASH` cookies. Sent to `googleapis.com` those cookies are not a credential at all,
/// so Google answered that the request needed one: the owner's "subscribe now says it
/// requires credentials", which was true, and which the app had caused by asking the wrong
/// server.
///
/// This asks `music.youtube.com` — the server those cookies belong to — with the same
/// headers every other call in the app already uses. `subscription/subscribe` and
/// `subscription/unsubscribe` take a channel id and answer with the state. A bearer token from
/// the Google sign-in works here too, so there is one path rather than two that can disagree
/// about who is signed in.
enum Subscriptions {
    private static let endpoint = "https://music.youtube.com/youtubei/v1/subscription/"

    /// nil on success, Google's own sentence on failure.
    static func set(_ subscribed: Bool, channelID: String) async -> String? {
        guard !channelID.isEmpty else { return "No channel to subscribe to." }

        let headers = await YouTubeAuth.headers()
        guard headers["Authorization"] != nil else {
            // No session cookies and no bearer token: there is no account to write to, and
            // saying so is better than a request that fails with a status code.
            return "Sign in from Settings first — subscribing writes to your account, and this device has no account."
        }
        return await call(subscribed ? "subscribe" : "unsubscribe", channelID: channelID, headers: headers)
    }

    private static func call(
        _ action: String,
        channelID: String,
        headers: [String: String]
    ) async -> String? {
        guard let url = URL(string: endpoint + action + "?prettyPrint=false") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": InnerTube.clientVersion,
            "hl": "en",
            "gl": "US",
        ]
        if let visitor = VisitorData.current { client["visitorData"] = visitor }

        let body: [String: Any] = [
            "context": ["client": client],
            "channelIds": [channelID],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return error.localizedDescription
        }
        if let failure = failure(in: data, response) { return failure }

        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        VisitorData.remember(from: object)

        // The answer states the state; when it does, it is the truth and the local list
        // follows it rather than the tap.
        if let state = object["subscribed"] as? Bool, state != (action == "subscribe") {
            return "YouTube Music did not change the subscription."
        }
        Trace.mark("subscription.\(action) ok")
        return nil
    }

    /// Google's own sentence, out of Google's own error object. A status code alone has
    /// never told anyone what to do.
    private static func failure(in data: Data, _ response: URLResponse) -> String? {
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

/// Which channels this device has subscribed to, so the button can say what it did.
///
/// Local, not fetched: the subscription list lives in the account, and reading it back to
/// answer "is this button pressed" would be a request per page.
enum SubscribedChannels {
    private static let key = "prism.subscribedChannels"

    static func contains(_ channelID: String) -> Bool {
        UserDefaults.standard.stringArray(forKey: key)?.contains(channelID) ?? false
    }

    static func remember(_ channelID: String, subscribed: Bool) {
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        if subscribed {
            if !list.contains(channelID) { list.append(channelID) }
        } else {
            list.removeAll { $0 == channelID }
        }
        UserDefaults.standard.set(list, forKey: key)
    }
}
