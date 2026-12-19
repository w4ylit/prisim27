import Foundation
import Security

/// Signing in without a web view.
///
/// Google's **device flow**: the app shows a short code, the listener types it at
/// `google.com/device` on a device they already trust, and the app polls until a
/// token arrives. Nothing is typed into this app, no password passes through it,
/// and there is no web view imitating a login page — which is exactly what makes
/// the browser route feel wrong to people who care.
///
/// Two identities are supported and either one works:
///
/// - **OAuth** (this file): a bearer token, refreshable, no password anywhere.
/// - **Session cookies** (`YouTubeSession`): what the web view leaves behind.
///
/// The headers are `async` because a bearer token can expire mid-session and
/// refreshing it is another request.
enum YouTubeAuth {
    /// Public client identifier for the TV surface of YouTube Music. It is not a
    /// secret — it names the kind of app — and the listener authorises it against
    /// their own account, which is the part that matters.
    static let clientID = "861556708454-d6dlm3lh05idd8npek18k6be8ba3oc68.apps.googleusercontent.com"
    /// Device flow accepts only a subset of Google's scopes, and it says
    /// `invalid_scope — invalid device flow scope` rather than naming the
    /// offender. So the scopes are tried narrow-first and the one that answers is
    /// remembered in the log: asking for the least we need is also the version
    /// that a listener is most likely to approve.
    static let scopes = [
        "https://www.googleapis.com/auth/youtube",
        "https://www.googleapis.com/auth/youtube.readonly",
        "https://www.googleapis.com/auth/youtube.force-ssl",
        "http://gdata.youtube.com https://www.googleapis.com/auth/youtube",
    ]

    /// The endpoints that answer for this client id. The modern-looking
    /// `oauth2.googleapis.com` pair belongs to Cloud-configured limited-input
    /// clients, not to this one.
    private static let codeEndpoint = "https://www.youtube.com/o/oauth2/device/code"
    private static let tokenEndpoint = "https://www.youtube.com/o/oauth2/token"

    struct Code {
        let deviceCode: String
        let userCode: String
        let verificationURL: String
        let interval: TimeInterval
        let expiresAt: Date
    }

    enum Failure: LocalizedError {
        case http(Int, String)
        case refused(String)
        case expired

        var errorDescription: String? {
            switch self {
            case .http(let code, let body):
                // Google's refusal text is the only thing that makes a 400
                // actionable, so it is never thrown away.
                let detail = body.isEmpty ? "" : ": \(body.prefix(120))"
                return "Google answered \(code)\(detail)"
            case .refused(let reason): return reason
            case .expired: return "The code expired before it was authorised"
            }
        }
    }

    // MARK: - Device flow

    /// Asks for a code, narrowing the scope until Google accepts one. A refused
    /// scope is a 400 whose body says `invalid_scope`, which is the only case
    /// worth retrying — every other refusal is handed straight up.
    static func requestCode() async throws -> Code {
        var lastRefusal: Error?
        for scope in scopes {
            do {
                let code = try await requestCode(scope: scope)
                Trace.mark("auth.scope accepted: \(scope.prefix(46))")
                return code
            } catch Failure.http(let status, let body) where status == 400 && body.lowercased().contains("scope") {
                Trace.mark("auth.scope refused: \(scope.prefix(30))")
                lastRefusal = Failure.http(status, body)
            }
        }
        // Every scope refused for the same reason says the client id is the
        // problem, not the scope: a client with no device flow refuses all of
        // them identically. Worth saying out loud rather than leaving a bare 400.
        if let lastRefusal {
            throw Failure.refused(
                "Google refused every scope for this client id (\(lastRefusal.localizedDescription)). "
                + "That means the identifier is not a device-flow client, not that a scope was wrong."
            )
        }
        throw Failure.refused("Google accepted none of the scopes this client can ask for")
    }

    private static func requestCode(scope: String) async throws -> Code {
        var request = URLRequest(url: URL(string: codeEndpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = form([
            "client_id": clientID,
            "scope": scope,
        ])

        let json = try await send(request)
        guard let device = json["device_code"] as? String,
              let user = json["user_code"] as? String,
              let url = json["verification_url"] as? String
        else { throw Failure.refused("Google sent no device code") }

        let interval = (json["interval"] as? Double) ?? 5
        let expires = (json["expires_in"] as? Double) ?? 1800
        return Code(
            deviceCode: device,
            userCode: user,
            verificationURL: url,
            interval: max(3, interval),
            expiresAt: Date().addingTimeInterval(expires)
        )
    }

    /// Polls until the listener authorises the code, it expires, or it is denied.
    /// Returns nothing — the tokens go straight to the keychain.
    static func waitForAuthorisation(_ code: Code) async throws {
        var interval = code.interval
        while Date() < code.expiresAt {
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))

            var request = URLRequest(url: URL(string: tokenEndpoint)!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 20
            request.httpBody = form([
                "client_id": clientID,
                "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])

            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]

            if status == 200, let access = json["access_token"] as? String {
                let refresh = json["refresh_token"] as? String ?? storedRefreshToken
                let lifetime = (json["expires_in"] as? Double) ?? 3600
                store(accessToken: access, refreshToken: refresh, expiresAt: Date().addingTimeInterval(lifetime))
                Trace.mark("auth.device authorised")
                return
            }

            switch (json["error"] as? String) ?? "" {
            case "authorization_pending":
                continue
            case "slow_down":
                interval += 5
                continue
            case "expired_token":
                throw Failure.expired
            case "access_denied":
                throw Failure.refused("Authorisation was declined")
            default:
                throw Failure.refused("Google answered \(status)")
            }
        }
        throw Failure.expired
    }

    // MARK: - Headers

    /// What every request to YouTube Music carries. Bearer if there are tokens,
    /// else the cookie hash from a web-view sign-in, else nothing (anonymous).
    static func headers() async -> [String: String] {
        if let token = await freshAccessToken() {
            return [
                "Authorization": "Bearer \(token)",
                "X-Goog-AuthUser": "0",
            ]
        }
        return YouTubeSessionHeaders.current()
    }

    static var isSignedIn: Bool {
        storedRefreshToken != nil || storedAccessToken != nil
    }

    /// Clears both identities. Async because the cookie side is main-actor
    /// isolated — and a synchronous call into it would not compile, which is the
    /// compiler saying the same thing.
    static func signOut() async {
        delete()
        // The account pages belonged to whoever just left.
        AccountStore.shared.clear()
        await MainActor.run { YouTubeSession.shared.signOut() }
    }

    // MARK: - Tokens

    private static let lock = NSLock()
    private static var cachedAccess: String?
    private static var cachedExpiry: Date?

    private static func freshAccessToken() async -> String? {
        lock.lock()
        let access = cachedAccess
        let expiry = cachedExpiry
        lock.unlock()

        if let access, let expiry, expiry.timeIntervalSinceNow > 60 { return access }
        guard let refresh = storedRefreshToken else { return access }

        // Expired: ask for another one. A failure here is silent — the request
        // falls back to anonymous rather than failing outright.
        do {
            var request = URLRequest(url: URL(string: tokenEndpoint)!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.timeoutInterval = 20
            request.httpBody = form([
                "client_id": clientID,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
            ])
            let json = try await send(request)
            guard let token = json["access_token"] as? String else { return nil }
            let lifetime = (json["expires_in"] as? Double) ?? 3600
            store(accessToken: token, refreshToken: storedRefreshToken, expiresAt: Date().addingTimeInterval(lifetime))
            Trace.mark("auth.refreshed")
            return token
        } catch {
            Trace.mark("auth.refresh failed: \(error.localizedDescription.prefix(30))")
            return nil
        }
    }

    private static var storedAccessToken: String? { read("access") }
    private static var storedRefreshToken: String? { read("refresh") }

    private static func store(accessToken: String, refreshToken: String?, expiresAt: Date) {
        lock.lock()
        cachedAccess = accessToken
        cachedExpiry = expiresAt
        lock.unlock()
        write(accessToken, key: "access")
        if let refreshToken { write(refreshToken, key: "refresh") }
    }

    // MARK: - Bits

    private static func form(_ fields: [String: String]) -> Data {
        let body = fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0.value)" }
            .joined(separator: "&")
        return Data(body.utf8)
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.http(-1, "") }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure.refused("Google sent something unreadable")
        }
        return json
    }

    // MARK: - Keychain

    private static func keychainQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: "prism.youtube.\(key)",
        ]
    }

    private static func write(_ value: String, key: String) {
        SecItemDelete(keychainQuery(key) as CFDictionary)
        var query = keychainQuery(key)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func read(_ key: String) -> String? {
        var query = keychainQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete() {
        for key in ["access", "refresh"] {
            lock.lock()
            cachedAccess = nil
            cachedExpiry = nil
            lock.unlock()
            SecItemDelete(keychainQuery(key) as CFDictionary)
        }
    }
}
