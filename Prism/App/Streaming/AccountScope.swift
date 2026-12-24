import Foundation

/// Which account a signed-in request is made as.
///
/// The music site's own page names the account the cookies belong to: `DATASYNC_ID` (the account),
/// `DELEGATED_SESSION_ID` (a brand or profile page), and `SESSION_INDEX`. Without them a request is
/// answered for the cookie jar's default identity, which is not always the account that has the
/// history, so the home page and history did not follow the listener. Requests now carry them the
/// way the web player does.
///
/// Port of the idea in BitChord-iOS's `sessionScope(fromShell:)` (GPL-3.0).
enum AccountScope {
    struct Scope {
        let signedIn: Bool
        /// False when the page carried no sign-in state at all, so "signed out" is not known.
        var answered: Bool = true
        let dataSyncId: String?
        let pageId: String?
        let authUser: String

        /// What `context.user.onBehalfOfUser` takes, only ever from a shell that said it is signed in.
        var onBehalfOfUser: String? { signedIn ? dataSyncId : nil }
    }

    /// Kept for an hour, but only for the sign-in it was read for. The scope was read once while
    /// signed out and kept, so a sign-in afterwards still used the signed-out answer.
    private static var cached: (scope: Scope, key: String, at: Date)?
    private static let lifetime: TimeInterval = 3600

    /// The scope for the current web sign-in, read from the music site and kept for an hour.
    /// Nil when there is no web sign-in (the device sign-in does not use cookies).
    @MainActor
    static func load() async -> Scope? {
        guard YouTubeSession.shared.isSignedIn, let key = YouTubeSession.shared.savedCookieHeader else {
            return nil
        }
        if let cached, cached.key == key, Date().timeIntervalSince(cached.at) < lifetime {
            return cached.scope
        }

        var request = URLRequest(url: URL(string: "https://music.youtube.com/")!)
        request.timeoutInterval = 15
        request.setValue(PlayerTimestamp.userAgent, forHTTPHeaderField: "User-Agent")
        for (field, value) in YouTubeSessionHeaders.current() {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let reply = try? await URLSession.shared.data(for: request),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200 else {
            Trace.mark("scope: music site did not answer")
            return nil
        }
        let html = String(decoding: reply.0, as: UTF8.self)
        let scope = parse(html)
        if scope.signedIn { cached = (scope, key, Date()) } else { cached = nil }
        YouTubeSession.shared.verify(signedIn: scope.signedIn)
        Trace.mark("scope: signed in \(scope.signedIn), account \(scope.dataSyncId != nil ? "yes" : "no"), page \(scope.pageId != nil ? "yes" : "no"), index \(scope.authUser)")
        return scope
    }

    /// Drops the remembered scope, so the next request reads it again.
    @MainActor
    static func forget() {
        cached = nil
    }

    /// The fields the page carries. Pure, so it can be tested on a saved page.
    static func parse(_ html: String) -> Scope {
        let signedIn = firstMatch(#""LOGGED_IN"\s*:\s*(true|false)"#, in: html) == "true"
        let pageId = firstMatch(#""DELEGATED_SESSION_ID"\s*:\s*"([^"]+)""#, in: html)
        let dataSync = normalise(firstMatch(#""DATASYNC_ID"\s*:\s*"([^"]+)""#, in: html))
        let index = firstMatch(#""SESSION_INDEX"\s*:\s*"?(\d+)"#, in: html) ?? "0"
        let answered = firstMatch(#""LOGGED_IN"\s*:\s*(true|false)"#, in: html) != nil
        return Scope(
            signedIn: signedIn,
            answered: answered,
            dataSyncId: signedIn ? dataSync : nil,
            pageId: signedIn ? pageId : nil,
            authUser: index
        )
    }

    /// The page sometimes writes the id as `account||channel`. The account is the part the request needs.
    private static func normalise(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard raw.contains("||") else { return raw }
        let parts = raw.components(separatedBy: "||")
        return parts.last(where: { !$0.isEmpty }) ?? parts.first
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
