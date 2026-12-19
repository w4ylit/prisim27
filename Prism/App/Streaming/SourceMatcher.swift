import Foundation

/// Finds the audio for a catalogue row.
///
/// YouTube Music is the catalogue: correct metadata, correct artwork, the whole
/// library. Its audio needs a signature transform and a PO token, which is a
/// later tranche (see `docs/STREAMING.md`). Until then a row is matched against
/// a source that hands out a directly playable URL, and the match is scored —
/// title, artist and duration — rather than taken on trust, because playing the
/// wrong song is worse than playing nothing.
enum SourceMatcher {
    struct Match {
        let song: SaavnSong
        let score: Double
    }

    /// Below this, the match is a guess and is refused.
    static let minimumScore: Double = 0.55

    static func bestMatch(for track: RemoteTrack) async -> SaavnSong? {
        let query = "\(track.title) \(track.artist)"
        guard let candidates = try? await JioSaavn.search(query, limit: 12), !candidates.isEmpty else {
            return nil
        }
        let scored = candidates
            .map { Match(song: $0, score: score($0, against: track)) }
            .sorted { $0.score > $1.score }
        guard let best = scored.first, best.score >= minimumScore else { return nil }
        return best.song
    }

    /// 0…1. Title carries most of it; artist and duration break ties, and a
    /// duration that disagrees by more than an intro is the strongest signal
    /// that this is a different recording.
    static func score(_ song: SaavnSong, against track: RemoteTrack) -> Double {
        let wantedTitle = normalise(track.title)
        let foundTitle = normalise(song.title)
        guard !wantedTitle.isEmpty, !foundTitle.isEmpty else { return 0 }

        var total = 0.0
        if wantedTitle == foundTitle {
            total += 0.55
        } else if foundTitle.contains(wantedTitle) || wantedTitle.contains(foundTitle) {
            total += 0.38
        } else {
            total += 0.22 * tokenOverlap(wantedTitle, foundTitle)
        }

        total += 0.25 * tokenOverlap(normalise(track.artist), normalise(song.artist))

        if track.duration > 0, song.duration > 0 {
            let delta = abs(track.duration - song.duration)
            switch delta {
            case ..<3: total += 0.20
            case ..<8: total += 0.14
            case ..<20: total += 0.06
            case ..<40: total += 0.0
            default: total -= 0.15  // a different edit, or a different song
            }
        }
        return max(0, min(1, total))
    }

    /// Lowercase, no bracketed qualifiers, no punctuation: "(From "Aashiqui 2")"
    /// and "(Remastered 2011)" must not decide a match.
    static func normalise(_ text: String) -> String {
        var result = text.lowercased()
        while let open = result.firstIndex(of: "("), let close = result[open...].firstIndex(of: ")") {
            result.removeSubrange(open...close)
        }
        while let open = result.firstIndex(of: "["), let close = result[open...].firstIndex(of: "]") {
            result.removeSubrange(open...close)
        }
        for word in ["feat.", "feat", "ft.", "ft", "official", "video", "audio", "lyrics", "remastered"] {
            result = result.replacingOccurrences(of: word, with: " ")
        }
        let allowed = result.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == " " ? Character(scalar) : " "
        }
        return String(allowed).split(separator: " ").joined(separator: " ")
    }

    /// How much of the two strings' vocabulary agrees, 0…1.
    static func tokenOverlap(_ left: String, _ right: String) -> Double {
        let leftTokens = Set(left.split(separator: " ").map(String.init))
        let rightTokens = Set(right.split(separator: " ").map(String.init))
        guard !leftTokens.isEmpty, !rightTokens.isEmpty else { return 0 }
        return Double(leftTokens.intersection(rightTokens).count) / Double(min(leftTokens.count, rightTokens.count))
    }
}
