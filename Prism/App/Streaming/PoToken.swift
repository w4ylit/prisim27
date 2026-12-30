import Foundation
import UIKit
import WebKit

/// PO tokens, minted the way Metrolist mints them.
///
/// Licence: the attestation parsing and the minting steps are ported from Metrolist's
/// `innertubex` library (`extraction/potoken`), and the BotGuard script below is taken from
/// Metrolist's `po_token.html`. Both are GPL-3.0, as Prism is.
///
/// The steps, in order:
/// 1. Fetch a desktop watch page for the video. It carries the BotGuard challenge and an event ID.
/// 2. Fetch the BotGuard interpreter the challenge names. Only Google's own hosts are trusted.
/// 3. Run the interpreter in a hidden WebKit page and take a BotGuard snapshot.
/// 4. Post the snapshot to `GenerateIT`, which answers with an integrity token and its lifetime.
/// 5. Create a minter from the integrity token. Each video then gets its own token from it.
///
/// The token goes in two places: `serviceIntegrityDimensions.poToken` in the player request, and
/// a `pot=` query item on the audio address the player is given.
@MainActor
enum PoToken {
    private static let requestKey = "O43z0dpjhgX20SCx4KAo"
    private static let googleAPIKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private static let consentCookie = "SOCS=CAI"
    private static let desktopAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
    /// How long before the server's lifetime a minter is replaced.
    private static let expiryMargin: TimeInterval = 600
    /// How long a token for one video is reused.
    private static let tokenLifetime: TimeInterval = 600

    private static var ready = false
    private static var expires = Date.distantPast
    private static var recent: [String: (token: String, at: Date)] = [:]

    /// The PO token for one video. Builds a minter first when there is none, or it has expired.
    static func token(for videoID: String) async throws -> String {
        if let hit = recent[videoID], Date().timeIntervalSince(hit.at) < tokenLifetime {
            return hit.token
        }
        do {
            if !ready || expires < Date() {
                try await build(videoID: videoID)
            }
            let host = PoTokenHost.shared
            _ = try await host.evaluate(
                "globalThis.__prismToken = {state:\"running\"}; "
                    + "obtainPoToken(\(PoTokenParse.u8Literal(videoID))).then(function(t){ "
                    + "globalThis.__prismToken = {state:\"ready\", value: Array.from(t).join(\",\")}; "
                    + "}).catch(function(error){ globalThis.__prismToken = {state:\"error\", value:String(error)}; }); \"started\";"
            )
            let raw = try await host.awaitResult("__prismToken")
            let token = try PoTokenParse.encodeToken(raw)
            recent[videoID] = (token, Date())
            return token
        } catch {
            // A failed step leaves no usable minter, so the next request builds a fresh one.
            ready = false
            Trace.mark("po token failed: \(error.localizedDescription.prefix(80))")
            throw error
        }
    }

    /// Adds the token to an audio address as `pot=`, unless the address already has one.
    nonisolated static func withToken(_ url: URL, _ token: String) -> URL {
        let text = url.absoluteString
        if text.contains("pot=") { return url }
        let separator = text.contains("?") ? "&" : "?"
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = token.addingPercentEncoding(withAllowedCharacters: allowed) ?? token
        return URL(string: text + separator + "pot=" + encoded) ?? url
    }

    // MARK: - Building a minter

    private static func build(videoID: String) async throws {
        let host = PoTokenHost.shared
        host.discard()

        var watch = URLComponents(string: "https://www.youtube.com/watch")!
        watch.queryItems = [URLQueryItem(name: "v", value: videoID), URLQueryItem(name: "app", value: "desktop")]
        let page = try await get(
            watch.url!,
            headers: ["User-Agent": desktopAgent, "Accept": "text/html", "Cookie": consentCookie],
            limit: 4 * 1024 * 1024
        )
        guard let context = PoTokenParse.webPageContext(page) else {
            throw PoTokenError.parse("the watch page has no BotGuard challenge")
        }
        let interpreterURL = try PoTokenParse.interpreterURL(fromChallenge: context.challenge)
        let interpreterData = try await get(URL(string: interpreterURL)!, headers: ["User-Agent": desktopAgent], limit: 8 * 1024 * 1024)
        guard let interpreter = String(data: interpreterData, encoding: .utf8) else {
            throw PoTokenError.parse("the interpreter is not text")
        }
        let challengeData = try PoTokenParse.challengeData(attestation: context.challenge, interpreter: interpreter)

        _ = try await host.evaluate("globalThis.yt = {config_: {EVENT_ID: \(PoTokenParse.jsLiteral(context.eventID))}}; window.yt = globalThis.yt; \"set\";")
        _ = try await host.evaluate(
            "globalThis.__prismSnapshot = {state:\"running\"}; "
                + "runBotGuard(\(challengeData)).then(function(result){ "
                + "globalThis.__prismSignal = result.webPoSignalOutput; "
                + "globalThis.__prismSnapshot = {state:\"ready\", value: result.botguardResponse}; "
                + "}).catch(function(error){ globalThis.__prismSnapshot = {state:\"error\", value:String(error)}; }); \"started\";"
        )
        let snapshot = try await host.awaitResult("__prismSnapshot")

        var post = URLRequest(url: URL(string: "https://www.youtube.com/api/jnn/v1/GenerateIT")!)
        post.httpMethod = "POST"
        post.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        post.setValue("application/json", forHTTPHeaderField: "Accept")
        post.setValue(desktopAgent, forHTTPHeaderField: "User-Agent")
        post.setValue(googleAPIKey, forHTTPHeaderField: "x-goog-api-key")
        post.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        post.httpBody = try JSONSerialization.data(withJSONObject: [requestKey, snapshot])
        let integrity = try PoTokenParse.integrity(try await fetch(post, limit: 1024 * 1024))

        _ = try await host.evaluate(
            "globalThis.__prismMinter = {state:\"running\"}; "
                + "createPoTokenMinter(globalThis.__prismSignal, \(integrity.javascript)).then(function(){ "
                + "globalThis.__prismMinter = {state:\"ready\", value:\"ready\"}; "
                + "}).catch(function(error){ globalThis.__prismMinter = {state:\"error\", value:String(error)}; }); \"started\";"
        )
        _ = try await host.awaitResult("__prismMinter")

        expires = Date().addingTimeInterval(max(60, Double(integrity.lifetime) - expiryMargin))
        ready = true
        Trace.mark("po token minter ready")
    }

    // MARK: - Network

    private static func get(_ url: URL, headers: [String: String], limit: Int) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        return try await fetch(request, limit: limit)
    }

    private static func fetch(_ request: URLRequest, limit: Int) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PoTokenError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard data.count <= limit else { throw PoTokenError.parse("a response is over its size limit") }
        return data
    }
}

enum PoTokenError: LocalizedError {
    case http(Int)
    case parse(String)
    case javascript(String)
    case timeout
    case host(String)

    var errorDescription: String? {
        switch self {
        case .http(let status): return "HTTP \(status) while minting a PO token"
        case .parse(let why): return "PO token: \(why)"
        case .javascript(let why): return "PO token script: \(why)"
        case .timeout: return "PO token timed out"
        case .host(let why): return "PO token page: \(why)"
        }
    }
}

// MARK: - WebKit host

/// The hidden page the BotGuard script runs in. It loads a Google page on the right origin, with
/// the script injected before anything else runs.
@MainActor
final class PoTokenHost: NSObject, WKNavigationDelegate {
    static let shared = PoTokenHost()

    private var view: WKWebView?
    private var loadWaiter: CheckedContinuation<Void, Error>?

    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// Throws the page away, so the next minter starts with a clean BotGuard state.
    func discard() {
        view?.stopLoading()
        view?.removeFromSuperview()
        view = nil
    }

    private func ensureLoaded() async throws -> WKWebView {
        if let view { return view }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: PoTokenScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        let created = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        created.customUserAgent = Self.userAgent
        created.navigationDelegate = self
        created.alpha = 0
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            window.addSubview(created)
        } else {
            Trace.mark("po token page has no window to attach to")
        }
        view = created
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            loadWaiter = continuation
            created.load(URLRequest(url: URL(string: "https://www.youtube.com/robots.txt")!))
        }
        return created
    }

    func evaluate(_ script: String) async throws -> String {
        let page = try await ensureLoaded()
        let value = try await page.evaluateJavaScript(script)
        return value as? String ?? ""
    }

    /// Polls a result the script leaves on the page. The script's promises cannot be awaited
    /// directly from here, so each one writes `{state, value}` to a global.
    func awaitResult(_ global: String) async throws -> String {
        let deadline = Date().addingTimeInterval(17)
        while Date() < deadline {
            let raw = try await evaluate("JSON.stringify(globalThis.\(global) || null)")
            if let data = raw.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
                switch object["state"] as? String {
                case "ready": return object["value"] as? String ?? ""
                case "error": throw PoTokenError.javascript(object["value"] as? String ?? "failed")
                default: break
                }
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        throw PoTokenError.timeout
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.loadWaiter?.resume()
            self.loadWaiter = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.loadWaiter?.resume(throwing: PoTokenError.host(message))
            self.loadWaiter = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.loadWaiter?.resume(throwing: PoTokenError.host(message))
            self.loadWaiter = nil
        }
    }
}

// MARK: - Parsing (pure)

/// The parsers. They only read text, so they run anywhere.
enum PoTokenParse {
    struct Context {
        let challenge: String
        let eventID: String
    }

    static func webPageContext(_ page: Data) -> Context? {
        let bytes = [UInt8](page)
        guard let challenge = challenge(in: bytes), let eventID = eventID(in: bytes) else { return nil }
        return Context(challenge: challenge, eventID: eventID)
    }

    /// The BotGuard challenge: the `ytAtN` wrapper first, then the `ytAtR` string.
    static func challenge(in bytes: [UInt8]) -> String? {
        if let found = ytAtN(in: bytes) { return found }
        if let raw = ytAtR(in: bytes) { return validated(raw) }
        return nil
    }

    private static func ytAtN(in bytes: [UInt8]) -> String? {
        var from = 0
        let marker = Array("ytAtN".utf8)
        while let at = find(bytes, marker, from: from) {
            var next = at + marker.count
            var found: String?
            if let open = find(bytes, [0x28], from: next) {
                var p = open + 1
                var quote: UInt8?
                var escaped = false
                var objectStart: Int?
                scan: while p < bytes.count {
                    let c = bytes[p]
                    if let q = quote {
                        if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == q { quote = nil }
                    } else if c == 0x22 || c == 0x27 {
                        quote = c
                    } else if c == 0x7B {
                        objectStart = p
                        break scan
                    } else if c == 0x29 {
                        break scan
                    }
                    p += 1
                }
                next = max(next, p)
                if let start = objectStart {
                    let object = object(bytes, from: start)
                    next = max(next, object.end)
                    if let wrapper = object.text, let raw = rawChallenge(inWrapper: wrapper) {
                        found = validated(raw)
                    }
                }
            }
            if let found { return found }
            from = next
        }
        return nil
    }

    private static func ytAtR(in bytes: [UInt8]) -> String? {
        guard let at = find(bytes, Array("ytAtR".utf8), from: 0),
              let equals = find(bytes, [0x3D], from: at + 5) else { return nil }
        var p = equals + 1
        while p < bytes.count, isSpace(bytes[p]) { p += 1 }
        return jsString(bytes, from: p)
    }

    /// The `R` value inside the `ytAtN` wrapper: a quoted string, or an object.
    private static func rawChallenge(inWrapper text: String) -> String? {
        let b = Array(text.utf8)
        for i in b.indices where b[i] == 0x52 {
            var j: Int
            let quoted = i > 0 && (b[i - 1] == 0x22 || b[i - 1] == 0x27) && i + 1 < b.count && b[i + 1] == b[i - 1]
            if quoted {
                j = i + 2
            } else if (i == 0 || !isWordByte(b[i - 1])) && i + 1 < b.count {
                j = i + 1
            } else {
                continue
            }
            while j < b.count, isSpace(b[j]) { j += 1 }
            guard j < b.count, b[j] == 0x3A else { continue }
            j += 1
            while j < b.count, isSpace(b[j]) { j += 1 }
            guard j < b.count else { return nil }
            if b[j] == 0x7B { return object(b, from: j).text }
            return jsString(b, from: j)
        }
        return nil
    }

    /// The challenge JSON, kept only as its `bgChallenge` field.
    private static func validated(_ raw: String) -> String? {
        guard let root = json(raw), root.count <= 256, let challenge = root["bgChallenge"] else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: ["bgChallenge": challenge], options: [.fragmentsAllowed]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func eventID(in bytes: [UInt8]) -> String? {
        var from = 0
        let marker = Array("ytcfg.set".utf8)
        while let at = find(bytes, marker, from: from) {
            guard let open = find(bytes, [0x28], from: at + marker.count) else { return nil }
            let scan = object(bytes, from: open + 1)
            from = max(scan.end, open + 1)
            if let text = scan.text, let config = json(text), config.count <= 256,
               let id = config["EVENT_ID"] as? String,
               !id.trimmingCharacters(in: .whitespaces).isEmpty, id.utf8.count <= 1024 {
                return id
            }
        }
        return nil
    }

    /// The interpreter URL the challenge names, checked against the hosts Google serves it from.
    static func interpreterURL(fromChallenge raw: String) throws -> String {
        guard let root = json(raw), let challenge = root["bgChallenge"] as? [String: Any],
              let interpreter = challenge["interpreterUrl"] as? [String: Any],
              let value = interpreter["privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"] as? String
        else {
            throw PoTokenError.parse("the challenge has no interpreter URL")
        }
        return try trustedInterpreterURL(value)
    }

    static func trustedInterpreterURL(_ value: String) throws -> String {
        guard value.utf8.count <= 2048 else { throw PoTokenError.parse("the interpreter URL is too long") }
        let raw = value.hasPrefix("//") ? "https:" + value : value
        guard let url = URL(string: raw), url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host, ["www.google.com", "www.gstatic.com"].contains(host),
              trustedPath(host: host, path: url.path)
        else {
            throw PoTokenError.parse("the interpreter URL is not a trusted address")
        }
        return url.absoluteString
    }

    private static func trustedPath(host: String, path: String) -> Bool {
        if path == "/botguard.js" { return true }
        guard host == "www.google.com", path.hasPrefix("/js/th/"), path.hasSuffix(".js") else { return false }
        let name = String(path.dropFirst("/js/th/".count).dropLast(3))
        return name.count >= 20 && name.count <= 256
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    /// The challenge data the BotGuard script runs from: the interpreter, its program and its name.
    static func challengeData(attestation raw: String, interpreter: String) throws -> String {
        guard let root = json(raw), let challenge = root["bgChallenge"] as? [String: Any] else {
            throw PoTokenError.parse("the attestation has no challenge")
        }
        let url = try interpreterURL(fromChallenge: raw)
        guard let hash = challenge["interpreterHash"], let program = challenge["program"],
              let name = challenge["globalName"] else {
            throw PoTokenError.parse("the challenge is incomplete")
        }
        let result: [String: Any] = [
            "interpreterJavascript": [
                "privateDoNotAccessOrElseSafeScriptWrappedValue": interpreter,
                "privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": url,
            ],
            "interpreterHash": hash,
            "program": program,
            "globalName": name,
        ]
        let data = try JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    /// The integrity token as a JavaScript byte array, and the lifetime the server gave it.
    static func integrity(_ data: Data) throws -> (javascript: String, lifetime: Int) {
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [Any], (2...3).contains(array.count),
              let encoded = array[0] as? String,
              let lifetime = (array[1] as? NSNumber)?.intValue
        else {
            throw PoTokenError.parse("the integrity response is malformed")
        }
        let bytes = try base64Decode(encoded)
        return (u8Literal(bytes), lifetime)
    }

    /// The minted token: a comma list of bytes, returned as URL-safe base64.
    static func encodeToken(_ list: String) throws -> String {
        let parts = list.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count <= 64 * 1024, !parts.isEmpty else { throw PoTokenError.parse("the token is empty") }
        var bytes = [UInt8]()
        bytes.reserveCapacity(parts.count)
        for part in parts {
            guard part.count >= 1, part.count <= 3, let value = Int(part), (0...255).contains(value) else {
                throw PoTokenError.parse("the token has an invalid byte")
            }
            bytes.append(UInt8(value))
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }

    /// `new Uint8Array([...])` for an identifier's UTF-8 bytes.
    static func u8Literal(_ identifier: String) -> String {
        u8Literal(Array(identifier.utf8))
    }

    private static func u8Literal(_ bytes: [UInt8]) -> String {
        "new Uint8Array([" + bytes.map { String($0) }.joined(separator: ",") + "])"
    }

    /// A JavaScript string literal for a value.
    static func jsLiteral(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: [])) ?? Data("[\"\"]".utf8)
        let wrapped = String(decoding: data, as: UTF8.self)
        return String(wrapped.dropFirst().dropLast())
    }

    private static func base64Decode(_ text: String) throws -> [UInt8] {
        guard text.utf8.count <= 64 * 1024 else { throw PoTokenError.parse("the integrity token is too long") }
        var normalized = text
            .replacingOccurrences(of: ".", with: "=")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while normalized.hasSuffix("=") { normalized.removeLast() }
        guard normalized.count % 4 != 1 else { throw PoTokenError.parse("the integrity token is malformed") }
        normalized += String(repeating: "=", count: (4 - normalized.count % 4) % 4)
        guard let data = Data(base64Encoded: normalized) else { throw PoTokenError.parse("the integrity token is malformed") }
        return [UInt8](data)
    }

    // MARK: - Helpers

    static func json(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func find(_ bytes: [UInt8], _ pattern: [UInt8], from: Int) -> Int? {
        guard !pattern.isEmpty, bytes.count >= pattern.count else { return nil }
        var i = max(0, from)
        let last = bytes.count - pattern.count
        while i <= last {
            if bytes[i] == pattern[0] {
                var same = true
                for k in 1..<pattern.count where bytes[i + k] != pattern[k] {
                    same = false
                    break
                }
                if same { return i }
            }
            i += 1
        }
        return nil
    }

    private static func isSpace(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    private static func isWordByte(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c == 0x24
    }

    /// The object literal that starts at `start` (after spaces), matched by its braces outside
    /// strings. Returns the text and the position after it.
    private static func object(_ bytes: [UInt8], from start: Int) -> (text: String?, end: Int) {
        var i = start
        while i < bytes.count, isSpace(bytes[i]) { i += 1 }
        guard i < bytes.count, bytes[i] == 0x7B else { return (nil, i) }
        let begin = i
        var depth = 0
        var quote: UInt8?
        var escaped = false
        while i < bytes.count {
            let c = bytes[i]
            i += 1
            if let q = quote {
                if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == q { quote = nil }
                continue
            }
            switch c {
            case 0x22, 0x27:
                quote = c
            case 0x7B:
                depth += 1
            case 0x7D:
                depth -= 1
                if depth == 0 {
                    return (String(decoding: bytes[begin..<i], as: UTF8.self), i)
                }
            default:
                break
            }
        }
        return (nil, bytes.count)
    }

    /// A quoted JavaScript string, with its escapes read.
    private static func jsString(_ bytes: [UInt8], from start: Int) -> String? {
        guard start < bytes.count, bytes[start] == 0x22 || bytes[start] == 0x27 else { return nil }
        let quote = bytes[start]
        var p = start + 1
        var out = [UInt8]()
        while p < bytes.count {
            let c = bytes[p]
            p += 1
            if c == quote { return String(decoding: out, as: UTF8.self) }
            if c != 0x5C {
                out.append(c)
                continue
            }
            guard p < bytes.count else { return nil }
            let e = bytes[p]
            p += 1
            switch e {
            case 0x62: out.append(0x08)
            case 0x66: out.append(0x0C)
            case 0x6E: out.append(0x0A)
            case 0x72: out.append(0x0D)
            case 0x74: out.append(0x09)
            case 0x75, 0x78:
                let digits = e == 0x75 ? 4 : 2
                guard p + digits <= bytes.count,
                      let code = UInt32(String(decoding: bytes[p..<(p + digits)], as: UTF8.self), radix: 16),
                      let scalar = Unicode.Scalar(code)
                else { return nil }
                out.append(contentsOf: Array(String(Character(scalar)).utf8))
                p += digits
            case 0x0A:
                continue
            default:
                out.append(e)
            }
        }
        return nil
    }
}

/// The BotGuard script. Its functions are the ones the minting steps call: `runBotGuard` takes a
/// snapshot, `createPoTokenMinter` builds the minter from the integrity token, and
/// `obtainPoToken` mints a token for an identifier.
enum PoTokenScript {
    static let source = #"""
    var bgVmFunctions = null;
    var poTokenMinter = null;
    function loadBotGuard(challengeData) {
      var bgVm = window[challengeData.globalName];
      bgVmFunctions = null;
      if (!bgVm || !bgVm.a) throw new Error("BotGuard VM is unavailable");
      var vmLoad = bgVm.a(challengeData.program, function(asyncSnapshotFunction, shutdownFunction, passEventFunction, checkCameraFunction) {
        bgVmFunctions = {
          asyncSnapshotFunction: asyncSnapshotFunction,
          shutdownFunction: shutdownFunction,
          passEventFunction: passEventFunction,
          checkCameraFunction: checkCameraFunction
        };
      }, true, undefined, function() {}, [[], []], undefined, false,
          [function() {}, function() {}, function() {}, function() {}, function() {}]);
      return Promise.resolve(vmLoad).then(function() {
        return new Promise(function(resolve, reject) {
          var attempts = 0;
          var interval = setInterval(function() {
            if (bgVmFunctions && bgVmFunctions.asyncSnapshotFunction) {
              clearInterval(interval);
              resolve(bgVmFunctions);
            } else if (++attempts >= 10000) {
              clearInterval(interval);
              reject(new Error("Timed out waiting for BotGuard snapshot function"));
            }
          }, 1);
        });
      });
    }
    function snapshot(vmFunctions, webPoSignalOutput) {
      return new Promise(function(resolve, reject) {
        try {
          vmFunctions.asyncSnapshotFunction(function(response) { resolve(response); }, [
            undefined,
            undefined,
            webPoSignalOutput,
            undefined
          ]);
        } catch (error) {
          reject(error);
        }
      });
    }
    function runBotGuard(challengeData) {
      var interpreter = challengeData.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue;
      if (!interpreter) throw new Error("BotGuard interpreter is unavailable");
      new Function(interpreter)();
      var webPoSignalOutput = [];
      return loadBotGuard({
        globalName: challengeData.globalName,
        program: challengeData.program
      }).then(function(vmFunctions) {
        return snapshot(vmFunctions, webPoSignalOutput);
      }).then(function(botguardResponse) {
        return { webPoSignalOutput: webPoSignalOutput, botguardResponse: botguardResponse };
      });
    }
    async function createPoTokenMinter(webPoSignalOutput, integrityToken) {
      var getMinter = webPoSignalOutput[0];
      if (typeof getMinter !== "function") throw new Error("BotGuard minter factory is unavailable");
      poTokenMinter = await getMinter(integrityToken);
      if (typeof poTokenMinter !== "function") throw new Error("BotGuard minter is unavailable");
    }
    async function obtainPoToken(identifier) {
      if (!poTokenMinter) throw new Error("BotGuard minter has not been initialized");
      var result = await poTokenMinter(identifier);
      if (!(result instanceof Uint8Array)) throw new Error("BotGuard returned an invalid token");
      return result;
    }
    """#
}
