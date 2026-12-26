import Foundation

/// Subscribing to an artist, as the signed-in account.
///
/// Three versions taught the same lesson: **which identity is asking**. The first posted to a
/// private endpoint with a guessed body and got `INVALID_ARGUMENT`. The second used the Data API,
/// which takes a bearer token, while the only identity most users have is a YouTube Music web
/// session whose credentials are `SAPISIDHASH` cookies. The current version asks
/// `music.youtube.com`, the server those cookies belong to, through `YouTubeWrite`, which is the
/// same path every other write and read uses.
enum Subscriptions {
    /// nil on success, Google's own sentence on failure.
    static func set(_ subscribed: Bool, channelID: String) async -> String? {
        guard !channelID.isEmpty else { return "No channel to subscribe to." }

        let action = subscribed ? "subscription/subscribe" : "subscription/unsubscribe"
        let answer = await YouTubeWrite.send(action, body: ["channelIds": [channelID]])
        if let failure = answer.failure { return failure }

        // The answer states the state; when it does, it is the truth and the list follows it.
        if let state = answer.json["subscribed"] as? Bool, state != subscribed {
            return "YouTube Music did not change the subscription."
        }
        Trace.mark("subscription \(subscribed ? "subscribe" : "unsubscribe") ok")
        return nil
    }
}

/// Which channels this device has subscribed to, so the button shows the right state at once.
///
/// With an account, the artist page's own subscribe state replaces this list whenever the page
/// loads (`adopt`). Without one, this list is the only record there is.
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
