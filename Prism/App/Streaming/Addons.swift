import Foundation
import Security
import SwiftUI

// MARK: - Protocol

/// An add-on: an ordinary HTTP server the listener points the app at. It answers JSON on three
/// paths and nothing is ever executed on this side:
///
/// - `GET {base}/manifest.json` says what the add-on is and what it can do.
/// - `GET {base}/search?q=…` answers with `tracks`.
/// - `GET {base}/stream/{id}` answers with the audio `url` for one of those tracks.
///
/// The ported behaviour follows BitChord-iOS (`BitChordKit/Sources/Sources/Addon`, GPL-3.0). The
/// settings a manifest declares are sent with every request, using their declared defaults, which
/// is what the reference host does. Anything an add-on says that this app cannot play is refused
/// with a reason, not guessed at.
enum AddonClient {
    static let userAgent = "Prism/1.0 (iPhone)"

    /// A user-added add-on, as stored.
    struct Saved: Codable, Identifiable, Hashable {
        var id: String { base }
        let base: String
        var name: String
    }

    struct Manifest {
        let id: String
        let name: String
        let resources: [String]
        /// Declared settings with their defaults, sent as query parameters.
        let defaults: [(String, String)]

        var displayName: String { name.isEmpty ? id : name }
    }

    struct Row {
        let id: String
        let title: String
        let artist: String
        let album: String
        let duration: Double?
        let artwork: URL?
        let format: String
        let streamURL: String?
    }

    struct Stream {
        let url: URL
        let format: String
        let transport: Transport?
        let sampleRate: Int?
        let bitDepth: Int?
    }

    enum Transport {
        case hls
        case dash
    }

    /// Why an add-on did not give a track. Shown in settings, and written to the log.
    enum Failure: LocalizedError {
        case notAWebAddress
        case notAnAddon
        case rejected(String)
        case http(Int)
        case noAudio(String)
        case encrypted
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .notAWebAddress: return "That is not a web address."
            case .notAnAddon: return "That address answered, but not with an add-on manifest."
            case .rejected(let why): return why
            case .http(let status): return "The add-on answered HTTP \(status)."
            case .noAudio(let why): return "The add-on gave no audio: \(why)"
            case .encrypted: return "The add-on offered DRM-protected audio, which this app cannot play."
            case .unsupported(let what): return "The add-on offered \(what), which this app cannot play yet."
            }
        }
    }

    // MARK: Addresses

    /// The base address with `/manifest.json` and trailing slashes removed, or nil when it is not
    /// a web address.
    static func normalise(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/manifest.json") { text.removeLast("/manifest.json".count) }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// The host only, for the screen and the log. The path of an add-on address can hold a token.
    static func redact(_ base: String) -> String {
        URL(string: base)?.host ?? "add-on"
    }

    // MARK: Manifest

    static func manifest(_ base: String) async throws -> Manifest {
        let json = try await getJSON(base + "/manifest.json")
        guard let dict = json as? [String: Any], let id = text(dict["id"]), !id.isEmpty else {
            throw Failure.notAnAddon
        }
        let resources = (dict["resources"] as? [Any])?.compactMap { $0 as? String } ?? []
        // An add-on that declares resources but not search cannot give a track.
        if !resources.isEmpty, !resources.contains(where: { $0.lowercased() == "search" }) {
            throw Failure.rejected("This add-on does not offer search.")
        }
        var defaults: [(String, String)] = []
        for case let setting as [String: Any] in (dict["settings"] as? [Any]) ?? [] {
            guard let key = text(setting["key"]), !key.isEmpty, let value = text(setting["default"]) else { continue }
            defaults.append((key, value))
        }
        return Manifest(
            id: id,
            name: text(dict["name"]) ?? "",
            resources: resources,
            defaults: defaults
        )
    }

    // MARK: Search and stream

    static func search(
        _ base: String,
        query: String,
        title: String,
        artist: String,
        defaults: [(String, String)]
    ) async throws -> [Row] {
        var items = defaults.map { URLQueryItem(name: $0.0, value: $0.1) }
        items.append(URLQueryItem(name: "q", value: query))
        if !title.isEmpty { items.append(URLQueryItem(name: "title", value: title)) }
        if !artist.isEmpty { items.append(URLQueryItem(name: "artist", value: artist)) }
        let json = try await getJSON(base + "/search", query: items)
        guard let dict = json as? [String: Any] else { throw Failure.notAnAddon }
        return ((dict["tracks"] as? [Any]) ?? []).compactMap { raw -> Row? in
            guard let row = raw as? [String: Any], let id = text(row["id"]), !id.isEmpty else { return nil }
            return Row(
                id: id,
                title: text(row["title"]) ?? "",
                artist: text(row["artist"]) ?? "",
                album: text(row["album"]) ?? "",
                duration: number(row["duration"]),
                artwork: (text(row["artworkURL"]) ?? text(row["albumArtworkURL"])).flatMap { URL(string: $0) },
                format: text(row["format"]) ?? "",
                streamURL: text(row["streamURL"])
            )
        }
    }

    static func stream(_ base: String, id: String, defaults: [(String, String)]) async throws -> Stream {
        // The id is one path segment, so a slash or a question mark in it cannot change the route.
        let segment = id.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "/?#[]@!$&'()*+,;=% ").inverted) ?? id
        let items = defaults.map { URLQueryItem(name: $0.0, value: $0.1) }
        let json = try await getJSON(base + "/stream/" + segment, query: items)
        guard let dict = json as? [String: Any] else { throw Failure.noAudio("no answer") }
        if let why = text(dict["error"]), !why.isEmpty { throw Failure.noAudio(why) }
        if isTruthy(dict["encrypted"]) { throw Failure.encrypted }
        guard let urlText = text(dict["url"]), let url = URL(string: urlText) else {
            throw Failure.noAudio("no address")
        }
        return Stream(
            url: url,
            format: text(dict["format"]) ?? "",
            transport: transport(dict),
            sampleRate: number(dict["sampleRate"]).map { $0 < 1_000 ? Int($0 * 1_000) : Int($0) },
            bitDepth: number(dict["bitDepth"]).map { Int($0) }
        )
    }

    /// The transport the add-on declares, when it declares one. A plain audio address has none.
    private static func transport(_ dict: [String: Any]) -> Transport? {
        let stated = (text(dict["manifest"]) ?? text(dict["mediaType"]) ?? text(dict["format"]) ?? "").lowercased()
        switch stated {
        case "hls", "m3u8", "application/x-mpegurl", "application/vnd.apple.mpegurl": return .hls
        case "dash", "mpd", "application/dash+xml": return .dash
        default: return nil
        }
    }

    // MARK: Matching

    /// The row that best matches a track, judged with the same score the JioSaavn match uses.
    static func bestRow(_ rows: [Row], for track: RemoteTrack) -> Row? {
        let scored = rows.compactMap { row -> (Row, Double)? in
            let song = SaavnSong(
                id: row.id,
                title: row.title,
                artist: row.artist,
                album: row.album,
                duration: row.duration ?? 0,
                artworkURL: row.artwork,
                encryptedMediaURL: "",
                supports320: false,
                isExplicit: false
            )
            guard let score = SourceMatcher.score(song, against: track) else { return nil }
            return (row, score)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= SourceMatcher.minimumScore else { return nil }
        return best.0
    }

    // MARK: Network

    private static func getJSON(_ address: String, query: [URLQueryItem] = []) async throws -> Any {
        guard var components = URLComponents(string: address) else { throw Failure.notAWebAddress }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw Failure.notAWebAddress }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.http(status) }
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw Failure.notAnAddon
        }
        return json
    }

    // MARK: JSON values

    /// A string, or a number written as one. Add-ons send both for the same field.
    private static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        if let flag = value as? Bool { return flag ? "true" : "false" }
        return nil
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    /// `encrypted` is `false` or absent for clear audio. A DRM name, or `true`, is refused.
    private static func isTruthy(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.doubleValue != 0 }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespaces).lowercased()
            return !trimmed.isEmpty && trimmed != "false" && trimmed != "none"
        }
        return false
    }
}

// MARK: - Saved add-ons

/// The add-ons the listener added, in the order they were added. Kept on the device only.
@MainActor
final class AddonStore: ObservableObject {
    static let shared = AddonStore()

    /// The Keychain, not UserDefaults: a new build is installed over a fresh app container, and
    /// that wipes UserDefaults, so every test build asked for the add-on addresses again. Keychain
    /// items survive a reinstall with the same signing.
    private static let service = "prism.addons"
    private static let account = "list"
    /// The old UserDefaults key, read once so an existing list is moved across.
    private static let legacyKey = "prism.addons.v1"

    @Published private(set) var addons: [AddonClient.Saved]

    private init() {
        if let data = Self.readKeychain(),
           let saved = try? JSONDecoder().decode([AddonClient.Saved].self, from: data) {
            addons = saved
        } else if let data = UserDefaults.standard.data(forKey: Self.legacyKey),
                  let saved = try? JSONDecoder().decode([AddonClient.Saved].self, from: data) {
            addons = saved
            save()
            UserDefaults.standard.removeObject(forKey: Self.legacyKey)
        } else {
            addons = []
        }
    }

    func add(_ base: String, name: String) {
        guard !addons.contains(where: { $0.base == base }) else { return }
        addons.append(AddonClient.Saved(base: base, name: name))
        save()
    }

    func remove(_ base: String) {
        addons.removeAll { $0.base == base }
        save()
    }

    /// Keeps the name an add-on reports about itself, when it has changed since it was added.
    func rename(_ base: String, to name: String) {
        guard !name.isEmpty, let index = addons.firstIndex(where: { $0.base == base }),
              addons[index].name != name
        else { return }
        addons[index].name = name
        save()
    }

    /// Puts the add-ons in the order given. Addresses not in the list keep their place at the end.
    func reorder(_ bases: [String]) {
        let rank = Dictionary(uniqueKeysWithValues: bases.enumerated().map { ($0.element, $0.offset) })
        addons = addons.enumerated()
            .sorted { lhs, rhs in
                let left = rank[lhs.element.base] ?? Int.max
                let right = rank[rhs.element.base] ?? Int.max
                return left != right ? left < right : lhs.offset < rhs.offset
            }
            .map { $0.element }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(addons) else { return }
        let match: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
        SecItemDelete(match as CFDictionary)
        var add = match
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func readKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
}

// MARK: - Settings panel

/// The add-ons section of Settings: the list, a field to add one, and what happened.
struct AddonSettingsPanel: View {
    /// Sources shows its own ordered list of add-ons, so it only needs the add form there.
    var showsList = true
    @ObservedObject private var store = AddonStore.shared
    @State private var address = ""
    @State private var status: String?
    @State private var checking = false
    @State private var refreshing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsList {
            Text("Add-ons are servers you trust to find and play songs. Songs they give are downloaded to the app's cache, then played from there.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(refreshing ? "Refreshing…" : "Refresh all") { refreshAll() }
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.accent)
                    .disabled(refreshing || store.addons.isEmpty)
            }

            ForEach(store.addons) { addon in
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(addon.name.isEmpty ? AddonClient.redact(addon.base) : addon.name)
                            .font(Theme.body(13))
                            .foregroundColor(Theme.textPrimary)
                        Text(AddonClient.redact(addon.base))
                            .font(Theme.micro(10))
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button("Remove") { store.remove(addon.base) }
                        .font(Theme.detail(12))
                        .foregroundColor(Theme.accent)
                }
            }

            }

            TextField("https://addon-address", text: $address)
                .font(Theme.body(13))
                .foregroundColor(Theme.textPrimary)
                .keyboardType(.URL)
                .autocapitalization(.none)
                .disableAutocorrection(true)

            HStack(spacing: 10) {
                Button(checking ? "Checking…" : "Add add-on") { add() }
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.accent)
                    .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer(minLength: 0)
            }

            if let status {
                Text(status)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    /// Asks every add-on again: name, defaults and whether it answers at all. The result is one line,
    /// so a single dead server is named rather than hidden in a list.
    private func refreshAll() {
        refreshing = true
        status = nil
        Task {
            let states = await StreamCache.shared.refreshAddonManifests()
            let ready = states.values.filter { $0 == "Ready" }.count
            let silent = states.count - ready
            if states.isEmpty {
                status = "There are no add-ons to refresh."
            } else if silent == 0 {
                status = "Refreshed \(states.count) add-on\(states.count == 1 ? "" : "s"). All ready."
            } else {
                status = "Refreshed \(states.count). \(ready) ready, \(silent) not answering."
            }
            refreshing = false
        }
    }

    private func add() {
        guard let base = AddonClient.normalise(address) else {
            status = AddonClient.Failure.notAWebAddress.localizedDescription
            return
        }
        checking = true
        status = nil
        Task {
            do {
                let manifest = try await AddonClient.manifest(base)
                store.add(base, name: manifest.displayName)
                address = ""
                status = "Added \(manifest.displayName)."
                Trace.mark("addon added \(AddonClient.redact(base))")
            } catch {
                status = error.localizedDescription
                Trace.mark("addon refused \(AddonClient.redact(base)): \(error.localizedDescription.prefix(40))")
            }
            checking = false
        }
    }
}
