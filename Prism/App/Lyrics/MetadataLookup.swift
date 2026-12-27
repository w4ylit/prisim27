import Foundation

/// Album and artist for a song that came without them. Two sources race, and the first one that
/// matches wins, as the lyrics race does:
///
/// - the enabled add-ons, through the same search the streams use. An add-on's search rows carry
///   their own album, artist and duration, so no extra protocol is needed;
/// - Deezer's public search, which needs no key and no account.
///
/// A match needs the same title, an artist that contains the first artist, and a duration within
/// three seconds, so a different recording is never taken for this one.
enum MetadataLookup {
    struct Found: Equatable {
        let album: String?
        let artist: String?
    }

    private static let deezerSearch = "https://api.deezer.com/search"
    private static let deezerDeadline: TimeInterval = 8

    static func find(title: String, artist: String, duration: TimeInterval) async -> Found? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstArtist = LocalPlayer.primaryArtist(artist)
        guard !cleanTitle.isEmpty, !firstArtist.isEmpty else { return nil }

        let addons: [AddonClient.Saved] = await MainActor.run {
            AddonStore.shared.addons.filter { ProviderPrefs.shared.isAddonOn($0.base) }
        }

        return await withTaskGroup(of: Found?.self) { group in
            group.addTask { await deezer(title: cleanTitle, artist: firstArtist, duration: duration) }
            for addon in addons {
                group.addTask { await fromAddon(addon.base, title: cleanTitle, artist: firstArtist, duration: duration) }
            }
            for await answer in group {
                if let answer {
                    group.cancelAll()
                    return answer
                }
            }
            return nil
        }
    }

    // MARK: Sources

    private static func fromAddon(_ base: String, title: String, artist: String, duration: TimeInterval) async -> Found? {
        do {
            let manifest = try await AddonClient.manifest(base)
            let rows = try await AddonClient.search(
                base,
                query: "\(title) \(artist)",
                title: title,
                artist: artist,
                defaults: manifest.defaults
            )
            for row in rows where matches(
                itemTitle: row.title, itemArtist: row.artist, itemDuration: row.duration ?? 0,
                title: title, artist: artist, duration: duration
            ) {
                return found(album: row.album, artist: row.artist)
            }
        } catch {
            Trace.mark("metadata add-on \(AddonClient.redact(base)) gave nothing")
        }
        return nil
    }

    private static func deezer(title: String, artist: String, duration: TimeInterval) async -> Found? {
        var components = URLComponents(string: deezerSearch)
        components?.queryItems = [
            URLQueryItem(name: "q", value: "artist:\"\(artist)\" track:\"\(title)\""),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = deezerDeadline
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]]
        else { return nil }

        for item in items {
            let itemTitle = item["title"] as? String ?? ""
            let itemArtist = (item["artist"] as? [String: Any])?["name"] as? String ?? ""
            let itemDuration = (item["duration"] as? Double) ?? Double(item["duration"] as? Int ?? 0)
            guard matches(itemTitle: itemTitle, itemArtist: itemArtist, itemDuration: itemDuration,
                          title: title, artist: artist, duration: duration)
            else { continue }
            let album = (item["album"] as? [String: Any])?["title"] as? String
            return found(album: album, artist: itemArtist)
        }
        return nil
    }

    // MARK: Matching

    static func matches(
        itemTitle: String, itemArtist: String, itemDuration: Double,
        title: String, artist: String, duration: Double
    ) -> Bool {
        let wantedTitle = normalize(title)
        let wantedArtist = normalize(artist)
        let theirArtist = normalize(itemArtist)
        guard !wantedTitle.isEmpty, !wantedArtist.isEmpty, !theirArtist.isEmpty else { return false }
        guard normalize(itemTitle) == wantedTitle else { return false }
        guard theirArtist.contains(wantedArtist) || wantedArtist.contains(theirArtist) else { return false }
        if duration > 0, itemDuration > 0, abs(itemDuration - duration) > 3 { return false }
        return true
    }

    /// Lower case, letters and digits only, so "Song (Remastered)" and "song" are the same title.
    static func normalize(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    private static func found(album: String?, artist: String?) -> Found? {
        let album = album?.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = Found(album: album?.isEmpty == false ? album : nil, artist: artist?.isEmpty == false ? artist : nil)
        return result.album == nil && result.artist == nil ? nil : result
    }
}
