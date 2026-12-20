import Foundation

/// The one place the app writes to the account instead of reading from it.
///
/// Subscribing goes to the same InnerTube endpoint the web client uses, with whatever
/// identity `YouTubeAuth` can produce. When that identity cannot subscribe — signed out, or
/// a token without the scope — Google's own sentence is handed back rather than a status
/// code, because "Unauthorized" says nothing and whatever Google wrote says what to do.
enum Subscriptions {
    /// nil on success, Google's message on failure.
    static func set(_ subscribed: Bool, channelID: String) async -> String? {
        guard !channelID.isEmpty else { return "No channel to subscribe to." }
        let path = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        var request = URLRequest(
            url: URL(string: "https://music.youtube.com/youtubei/v1/\(path)?key=\(InnerTube.apiKey)")!
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.timeoutInterval = 15
        for (field, value) in await YouTubeAuth.headers() {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "WEB_REMIX",
                    "clientVersion": InnerTube.clientVersion,
                    "hl": "en",
                    "gl": "US",
                ],
            ],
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

        guard let http = response as? HTTPURLResponse else {
            return "YouTube Music gave no answer."
        }
        if (200..<300).contains(http.statusCode) { return nil }

        // Google's own sentence, out of Google's own error object.
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String,
           !message.isEmpty {
            return message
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
