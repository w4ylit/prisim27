import Foundation

/// SimpMusic: community lyrics keyed by the YouTube video id. Its answer lists several
/// recordings with their lengths; the one closest to the audio we play is the one to use.
enum SimpMusicLyrics {
    private static let agent = "SimpMusicLyrics/1.0"

    static func fetch(videoID: String, duration: TimeInterval) async -> LyricsDocument? {
        guard isVideoID(videoID),
              let url = URL(string: "https://api-lyrics.simpmusic.org/v1/\(videoID)"),
              let body = await RemoteLyrics.get(url, agent: agent),
              let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              root["type"] as? String == "success",
              let hits = root["data"] as? [[String: Any]], !hits.isEmpty
        else { return nil }

        let seconds = Int(duration.rounded())
        let best = hits.min { lengthDelta($0, seconds) < lengthDelta($1, seconds) }
        guard let hit = best else { return nil }

        // Rich sync first, then the plain line-synced text, as SimpMusic itself ranks them.
        let text = nonEmpty(hit["richSyncLyrics"] as? String) ?? nonEmpty(hit["syncedLyrics"] as? String)
        guard let text else { return nil }
        return RemoteLyrics.makeDocument(withoutCredit(text), source: .simpMusic)
    }

    private static func lengthDelta(_ hit: [String: Any], _ seconds: Int) -> Int {
        let length = (hit["durationSeconds"] as? NSNumber)?.intValue ?? 0
        return abs(length - seconds)
    }

    /// Some uploads carry a credit line as if it were a lyric; it is not sung and is dropped.
    private static func withoutCredit(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .filter { line in
                let stripped = line.replacingOccurrences(
                    of: #"^(\[\d{1,2}:\d{2}\.\d{2,3}\])+"#,
                    with: "",
                    options: .regularExpression
                )
                return stripped.trimmingCharacters(in: .whitespaces).lowercased() != "synced by noob.exe"
            }
            .joined(separator: "\n")
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func isVideoID(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}

/// Limusic: lyrics keyed by the YouTube video id, with each line's start in milliseconds.
/// Instrumentals and answers for a different video are refused.
enum LimusicLyrics {
    private static let agent = "Prism/1.0 (personal use; github.com/w4ylit/prisim27)"

    static func fetch(videoID: String) async -> LyricsDocument? {
        guard videoID.count == 11,
              let url = URL(string: "https://lyrics.limusic.app/v1/lyrics/\(videoID)"),
              let body = await RemoteLyrics.get(url, agent: agent),
              let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              root["video_id"] as? String == videoID,
              root["instrumental"] as? Bool != true,
              let lines = root["lines"] as? [[String: Any]]
        else { return nil }

        // Only lines with a start time can follow the audio; the rest would sit still.
        let timed: [LyricLine] = lines.compactMap { line in
            guard let ms = (line["time_ms"] as? NSNumber)?.doubleValue else { return nil }
            let text = (line["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return LyricLine(time: ms / 1000, text: text)
        }
        guard !timed.isEmpty else { return nil }
        return LyricsDocument(lines: timed.sorted { $0.time < $1.time }, source: .limusic)
    }
}
