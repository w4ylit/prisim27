import Foundation

// LyricsPlus: word-timed lyrics from two community servers, tried in order.
// The request and the KPOE reading follow Mornye's `lyrics_plus` (LGPL-3.0, zarzet);
// the conversion to our word-timed LRC is written here.
enum LyricsPlusSource {
    private static let endpoints = [
        "https://lyricsplus.prjktla.my.id/v2/lyrics/get",
        "https://lyricsplus.binimum.org/v2/lyrics/get",
    ]

    private struct Response: Decodable {
        let lyrics: [Line]?
    }

    private struct Line: Decodable {
        let time: Double?          // milliseconds
        let text: String?
        let syllabus: [Syllable]?
    }

    private struct Syllable: Decodable {
        let text: String?
        let time: Double?          // milliseconds
        let isBackground: Bool?

        enum CodingKeys: String, CodingKey {
            case text, time
            case isBackground = "isbackground"
        }
    }

    static func fetch(title: String, artist: String, duration: TimeInterval) async -> LyricsDocument? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        for endpoint in endpoints {
            guard var components = URLComponents(string: endpoint) else { continue }
            var items = [
                URLQueryItem(name: "title", value: title),
                URLQueryItem(name: "artist", value: artist),
            ]
            if duration > 0 {
                items.append(URLQueryItem(name: "duration", value: String(format: "%.3f", duration)))
            }
            components.queryItems = items

            // A 404 or a dead server returns nil here, and the next server is tried.
            guard let body = await RemoteLyrics.get(components.url),
                  let response = try? JSONDecoder().decode(Response.self, from: body),
                  let text = lrc(from: response.lyrics ?? []),
                  let document = TropHTTP.document(LyricParser.parseLRC(text), source: .lyricsPlus)
            else { continue }
            return document
        }
        return nil
    }

    /// Word-timed LRC: `[mm:ss.xx]` per line, `<mm:ss.xx>word` per word. Background vocals are
    /// left out, because the panel shows the main vocal only.
    private static func lrc(from lines: [Line]) -> String? {
        var output: [String] = []
        for line in lines {
            guard let time = line.time else { continue }
            let syllables = (line.syllabus ?? []).filter { !($0.text ?? "").isEmpty }
            let main = syllables.filter { $0.isBackground != true }
            let words = main.isEmpty ? syllables : main

            if !words.isEmpty {
                let body = words.map { "<\(stamp($0.time ?? time))>\($0.text ?? "")" }.joined()
                output.append("[\(stamp(time))]\(body)")
            } else {
                let text = (line.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { output.append("[\(stamp(time))]\(text)") }
            }
        }
        let joined = output.joined(separator: "\n")
        return joined.isEmpty ? nil : joined
    }

    /// `mm:ss.xx` from milliseconds, as Mornye writes it: centiseconds, or three digits when the
    /// milliseconds are not a whole centisecond.
    static func stamp(_ milliseconds: Double) -> String {
        let ms = max(0, Int(milliseconds.rounded()))
        let seconds = ms / 1000
        let fraction = ms % 10 == 0
            ? String(format: "%02ld", (ms % 1000) / 10)
            : String(format: "%03ld", ms % 1000)
        return String(format: "%02ld:%02ld", seconds / 60, seconds % 60) + "." + fraction
    }
}
