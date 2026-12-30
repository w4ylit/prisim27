import Foundation
import StreamResolution

/// The signed-in YouTube session as the resolver's `StreamAuthProvider`. BitChord reads its
/// InnerTube client for this (`InnerTubeStreamAuth`); Prism's equivalent is the cookie header the
/// rest of the app already sends (`YouTubeSessionHeaders`), so a resolve signs in as the same
/// account the rest of the app does.
///
/// Nil when signed out: the resolver then makes anonymous requests, as it does today.
struct PrismStreamAuth: StreamAuthProvider {
    func streamAuthSession() async -> StreamAuthSession? {
        let headers = YouTubeSessionHeaders.current()
        guard let cookie = headers["Cookie"], !cookie.isEmpty else {
            Trace.mark("auth: signed out, anonymous request")
            return nil
        }
        Trace.mark("auth: signed in, cookie \(cookie.count) chars")
        return StreamAuthSession(cookie: cookie, authUser: headers["X-Goog-AuthUser"] ?? "0")
    }
}
