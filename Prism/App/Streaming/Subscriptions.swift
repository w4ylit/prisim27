import Foundation

/// The one place the app writes to the account instead of reading from it.
///
/// The first version posted to YouTube's private `subscription/subscribe` endpoint with a
/// body guessed from the web client's shape. Google answered "request contains an invalid
/// argument" — its own words, which is the only useful thing that attempt produced. This
/// uses the documented Data API instead: a request whose body and error messages are both
/// written down, so a failure says what is wrong rather than that something is.
///
/// It still needs the right account: signing in with `youtube.readonly` cannot subscribe, and
/// Google says so in as many words, which the page shows under the button.
enum Subscriptions {
    private static let endpoint = "https://www.googleapis.com/youtube/v3/subscriptions"

    /// nil on success, Google's message on failure.
    static func set(_ subscribed: Bool, channelID: String) async -> String? {
        guard !channelID.isEmpty else { return "No channel to subscribe to." }

        let auth = await YouTubeAuth.headers()
        guard let authorization = auth["Authorization"] else {
            // The web session's cookies can read the account and cannot write to it; the
            // Data API wants the Google sign-in from Settings.
            return "Subscribing needs the Google sign-in from Settings — the YouTube Music session can read the account but not change it."
        }
        return subscribed
            ? await insert(channelID, authorization)
            : await remove(channelID, authorization)
    }

    private static func insert(_ channelID: String, _ authorization: String) async -> String? {
        guard let url = URL(string: endpoint + "?part=snippet") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let body: [String: Any] = [
            "snippet": [
                "resourceId": [
                    "kind": "youtube#channel",
                    "channelId": channelID,
                ],
            ],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return await send(request)
    }

    /// Removing needs the subscription's own id, which is not the channel's: it is asked for,
    /// then used. A channel that is not subscribed has no id, and is already done.
    private static func remove(_ channelID: String, _ authorization: String) async -> String? {
        var components = URLComponents(string: endpoint)
        components?.queryItems = [
            URLQueryItem(name: "part", value: "id"),
            URLQueryItem(name: "mine", value: "true"),
            URLQueryItem(name: "forChannelId", value: channelID),
        ]
        guard let url = components?.url else { return nil }

        var listing = URLRequest(url: url)
        listing.setValue(authorization, forHTTPHeaderField: "Authorization")
        listing.timeoutInterval = 15

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: listing)
        } catch {
            return error.localizedDescription
        }
        if let failure = failure(in: data, response) { return failure }

        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = object["items"] as? [[String: Any]],
              let id = items.first?["id"] as? String,
              !id.isEmpty
        else { return nil }

        guard let deleteURL = URL(string: endpoint + "?id=" + id) else { return nil }
        var delete = URLRequest(url: deleteURL)
        delete.httpMethod = "DELETE"
        delete.setValue(authorization, forHTTPHeaderField: "Authorization")
        delete.timeoutInterval = 15
        return await send(delete)
    }

    private static func send(_ request: URLRequest) async -> String? {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return error.localizedDescription
        }
        return failure(in: data, response)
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
        return "YouTube refused the request (HTTP \(http.statusCode))."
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
