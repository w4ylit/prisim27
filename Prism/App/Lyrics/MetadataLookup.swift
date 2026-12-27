import Foundation

/// Album and artist for a streamed song that came without them, from Deezer's public search.
///
/// Deezer's search needs no key and no account. Mornye's Deezer provider reads its metadata the same
/// way; its signed-session part is for downloads and is not used here. A match needs the same title,
/// an artist that contains the first artist, and a duration within a few seconds, so a different
/// recording is never taken for this one.
enum MetadataLookup {
    struct Found: Equatable {
        let album: String?
        let artist: String?
    }

    private static let base = "https://api.deezer.com/search"
    private static let deadline: TimeInterval = 8

    static func find(title: String, artist: String, duration: TimeInterval) async -> Found? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstArtist = LocalPlayer.primaryArtist(artist)
        guard !cleanTitle.isEmpty, !firstArtist.isEmpty else { return nil }

        var components = URLComponents(string: base)
        components?.queryItems = [
            URLQueryItem(name: "q", value: "artist:\"\(firstArtist)\" track:\"\(cleanTitle)\""),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = deadline
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]]
        else { return nil }

        let wantedTitle = normalize(cleanTitle)
        let wantedArtist = normalize(firstArtist)
        for item in items {
            guard let itemTitle = item["title"] as? String, normalize(itemTitle) == wantedTitle else { continue }
            let itemArtist = (item["artist"] as? [String: Any])?["name"] as? String ?? ""
            guard normalize(itemArtist).contains(wantedArtist) || wantedArtist.contains(normalize(itemArtist)),
                  !itemArtist.isEmpty
            else { continue }
            let itemDuration = (item["duration"] as? Double) ?? Double(item["duration"] as? Int ?? 0)
            if duration > 0, itemDuration > 0, abs(itemDuration - duration) > 3 { continue }
            let album = (item["album"] as? [String: Any])?["title"] as? String
            return Found(album: album.flatMap { $0.isEmpty ? nil : $0 }, artist: itemArtist)
        }
        return nil
    }

    /// Lower case, letters and digits only, so "Song (Remastered)" and "song" are the same title.
    static func normalize(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}
