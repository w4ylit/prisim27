import CryptoKit
import Foundation
import Security
import WebKit

/// The signed-in YouTube Music session, if there is one.
///
/// Sign-in happens in a web view of the real site — the same thing BitChord does,
/// and the only route that does not ask for an app password. Google leaves the
/// session as cookies, and InnerTube accepts those cookies as an identity when
/// they are signed: `SAPISIDHASH <timestamp>_<sha1(timestamp + " " + SAPISID +
/// " " + origin)>`. That is what this turns them into.
///
/// The cookies are a **credential**: anyone holding them is the account. They go
/// in the keychain, never in `UserDefaults`, and `signOut` deletes them.
@MainActor
final class YouTubeSession: ObservableObject {
    static let shared = YouTubeSession()

    @Published private(set) var isSignedIn = false
    /// Goes up each time the signed-in account changes (a sign-in, or a sign-out). Screens that
    /// show the account's own things reload when it does.
    @Published private(set) var generation = 0
    /// Shown in Settings so the state is never a mystery.
    @Published private(set) var accountLabel: String?

    private struct Stored: Codable {
        var sapisid: String
        /// The whole `Cookie:` line, because the library pages check it. A
        /// SAPISIDHASH on its own proves who is asking; the cookie says which
        /// session is doing the asking, and YouTube Music wants both.
        var cookies: String?
        var label: String?
    }

    private var stored: Stored?
    private static let keychainAccount = "prism.youtube.session"

    /// Whether YouTube Music agreed the saved sign-in is live. Nil until it has been asked. The app
    /// used to show "signed in" from the Keychain alone, while the music site answered signed out.
    @Published private(set) var verified: Bool?

    /// Called with the music site's answer each time it is asked.
    func verify(signedIn: Bool) {
        if verified != signedIn {
            Trace.mark("signin: music site says signed in \(signedIn)")
        }
        verified = signedIn
    }

    private init() {
        stored = Self.readKeychain()
        // Written once per launch, so a reinstall that loses the session shows in the trace.
        Trace.mark("session: keychain \(stored == nil ? "empty" : "found")")
        isSignedIn = stored != nil
        accountLabel = stored?.label
        YouTubeSessionHeaders.set(sapisid: stored?.sapisid, cookies: stored?.cookies)
    }

    /// The sign-in cookies as one header. Kept in the Keychain, so it survives a reinstall; the sign-in
    /// page is seeded with it so a reinstalled app opens already signed in.
    var savedCookieHeader: String? { stored?.cookies }

    /// Called by the sign-in web view once the cookies are there.
    func adopt(cookieHeader: String, label: String?) {
        guard let sapisid = Self.sapisid(from: cookieHeader) else {
            Trace.mark("signin: no SAPISID in cookies")
            return
        }
        let record = Stored(sapisid: sapisid, cookies: Self.normalised(cookieHeader), label: label)
        // The web view reports cookies after every page, so only a real change counts as a new account.
        let changed = stored?.sapisid != record.sapisid || stored?.cookies != record.cookies
        stored = record
        YouTubeSessionHeaders.set(sapisid: sapisid, cookies: record.cookies)
        verified = nil
        isSignedIn = true
        accountLabel = label
        Self.writeKeychain(record)
        if changed {
            AccountStore.shared.clear()
            generation += 1
        }
        Trace.mark("signin: adopted \(label.map { String($0.prefix(24)) } ?? "account")")
    }

    /// What asking the music site about a fresh sign-in found.
    enum SignInCheck: Equatable {
        /// The site says this is a signed-in account.
        case accepted
        /// The site answered, and it is not signed in. The sign-in has been removed.
        case rejected
        /// The site could not be asked. The sign-in is kept, and the check can run again.
        case unreachable
    }

    /// Asks YouTube Music whether the sign-in just adopted is live. The app used to say "signed in"
    /// from the cookies alone, so a refused sign-in stayed on screen until a later request noticed.
    func checkAdopted() async -> SignInCheck {
        guard isSignedIn else { return .rejected }
        AccountScope.forget()
        guard let scope = await AccountScope.load(), scope.answered else { return .unreachable }
        if scope.signedIn {
            Trace.mark("signin: music site accepted")
            return .accepted
        }
        Trace.mark("signin: music site refused, removed")
        signOut()
        return .rejected
    }

    func signOut() {
        let wasSignedIn = stored != nil
        stored = nil
        verified = nil
        YouTubeSessionHeaders.set(sapisid: nil, cookies: nil)
        isSignedIn = false
        accountLabel = nil
        Self.deleteKeychain()
        // The web view's cookies have to go too, or the next visit is still signed in.
        SignInCookies.clear()
        if wasSignedIn {
            AccountStore.shared.clear()
            generation += 1
            // The streamed copies were minted for this account, so they go with it.
            Task { @MainActor in StreamCache.shared.clearCachedStreams() }
        }
        Trace.mark("signin: signed out")
    }

    /// Headers for every InnerTube request. Empty when signed out, which is the
    /// same anonymous state the app had before this existed.
    func headers() -> [String: String] {
        YouTubeSessionHeaders.current()
    }

    /// What a web view needs to keep the session alive between launches.
    var cookieHeader: String? {
        guard let stored else { return nil }
        return "SAPISID=\(stored.sapisid); __Secure-3PAPISID=\(stored.sapisid)"
    }

    // MARK: - Bits

    /// `document.cookie` arrives as one line; WebKit hands over `name=value`
    /// pairs. Both are valid `Cookie:` values once trimmed of stray newlines.
    /// The cookie header to save and send, built the way the other YouTube Music clients do it:
    /// one value per cookie name, a music.youtube.com cookie beating a .youtube.com one, which beats
    /// a google.com one, and expired cookies dropped. Sending every duplicate made YouTube read the
    /// wrong SID, so the account looked signed out.
    nonisolated static func header(from cookies: [HTTPCookie], now: Date = Date()) -> String {
        func rank(_ domain: String) -> Int {
            let d = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            if d == "music.youtube.com" { return 3 }
            if d == "youtube.com" || d.hasSuffix(".youtube.com") { return 2 }
            if d == "google.com" || d.hasSuffix(".google.com") { return 1 }
            return 0
        }
        var best: [String: HTTPCookie] = [:]
        for cookie in cookies where rank(cookie.domain) > 0 {
            if let expires = cookie.expiresDate, expires < now { continue }
            if let current = best[cookie.name] {
                let better = rank(cookie.domain) > rank(current.domain)
                    || (rank(cookie.domain) == rank(current.domain)
                        && (cookie.expiresDate ?? .distantFuture) > (current.expiresDate ?? .distantFuture))
                if better { best[cookie.name] = cookie }
            } else {
                best[cookie.name] = cookie
            }
        }
        return best.keys.sorted().map { "\($0)=\(best[$0]!.value)" }.joined(separator: "; ")
    }

    private static func normalised(_ header: String) -> String? {
        let value = header
            .replacingOccurrences(of: "\n", with: "; ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func sapisid(from header: String) -> String? {
        for pair in header.split(separator: ";") {
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            for name in ["__Secure-3PAPISID=", "SAPISID="] {
                if trimmed.hasPrefix(name) {
                    let value = String(trimmed.dropFirst(name.count))
                    if value.count > 10 { return value }
                }
            }
        }
        return nil
    }

    // MARK: - Keychain

    private static func deleteKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func writeKeychain(_ record: Stored) {
        deleteKeychain()
        guard let data = try? JSONEncoder().encode(record) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readKeychain() -> Stored? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }
}

/// The web view's data store, exposed so the sign-in view and sign-out agree on it.
enum WKWebsiteDataStoreHolder {
    static let store = WKWebsiteDataStore.default()
    static let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
}

/// The web view's cookie jar, kept apart so sign-out can clear it.
enum SignInCookies {
    static func clear() {
        let store = WKWebsiteDataStoreHolder.store
        // The completion-handler form on purpose: the bare call resolves to the
        // `async` overload in this SDK, and this runs from a synchronous command.
        store.removeData(
            ofTypes: WKWebsiteDataStoreHolder.allTypes,
            modifiedSince: .distantPast,
            completionHandler: {}
        )
    }
}

/// The session headers, readable from any thread.
///
/// The request builders are `async` and not main-actor isolated, so the signed-in
/// identity is kept here under a lock rather than reached through the observable
/// singleton. The hash is computed per request because the timestamp is part of
/// what Google verifies.
enum YouTubeSessionHeaders {
    private static let lock = NSLock()
    private static var sapisid: String?
    private static var cookieHeader: String?

    static func set(sapisid value: String?, cookies: String? = nil) {
        lock.lock()
        sapisid = value
        cookieHeader = cookies
        lock.unlock()
    }

    static func current() -> [String: String] {
        lock.lock()
        let secret = sapisid
        let cookies = cookieHeader
        lock.unlock()
        guard let secret else { return [:] }

        let origin = "https://music.youtube.com"
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let digest = Insecure.SHA1.hash(data: Data("\(timestamp) \(secret) \(origin)".utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        var headers = [
            "Authorization": "SAPISIDHASH \(timestamp)_\(hash)",
            "X-Origin": origin,
            "X-Goog-AuthUser": "0",
        ]
        if let cookies, !cookies.isEmpty { headers["Cookie"] = cookies }
        return headers
    }
}
