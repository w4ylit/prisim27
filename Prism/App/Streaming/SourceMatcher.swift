import Foundation

/// Finds the audio for a catalogue row.
///
/// YouTube Music is the catalogue: correct metadata, correct artwork, the whole library.
/// Its audio needs a signature transform and a PO token, which is a later tranche (see
/// `docs/STREAMING.md`). Until then a row is matched against a source that hands out a
/// directly playable URL, and the match is scored — title, every artist, the album and the
/// duration — rather than taken on trust, because a search list's first result is a different
/// recording often enough to be worth the arithmetic.
///
/// The owner's complaint was exact: the same search returning "a weird version". Three things
/// cause that, and all three are answered here. The query names the album as well as the
/// artist, so the record comes up beside its covers. The score counts the album, so the
/// record beats them. And a candidate that advertises a version the request did not ask for —
/// live, remix, cover, karaoke, sped up — is pushed below the line rather than played.
enum SourceMatcher {
    struct Match {
        let song: SaavnSong
        let score: Double
    }

    /// Below this, the match is a guess and is refused. It used to be 0.55, which a
    /// same-title-different-recording pair could clear on its own.
    static let minimumScore: Double = 0.62

    /// Words that name a different recording of the same song.
    private static let versions = [
        "live", "remix", "cover", "karaoke", "instrumental", "acoustic",
        "slowed", "reverb", "8d", "sped up", "nightcore", "tribute", "made famous",
    ]

    static func bestMatch(for track: RemoteTrack) async -> SaavnSong? {
        // The rich query first: the album is what separates the record from the upload that
        // borrowed its name.
        let rich = [track.title, track.artist, track.album]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        var candidates: [SaavnSong] = []
        if !rich.isEmpty, let found = try? await JioSaavn.search(rich, limit: 20) {
            candidates = found
        }
        if candidates.isEmpty {
            let simple = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
            candidates = (try? await JioSaavn.search(simple, limit: 20)) ?? []
        }
        guard !candidates.isEmpty else { return nil }

        let scored = candidates
            .map { Match(song: $0, score: score($0, against: track)) }
            .sorted { $0.score > $1.score }
        guard let best = scored.first, best.score >= minimumScore else { return nil }
        return best.song
    }

    /// 0…1. Title carries most of it; the artists and the album break ties; a duration that
    /// disagrees by more than an intro is the strongest signal that this is a different
    /// recording, and a version the request did not ask for is stronger still.
    static func score(_ song: SaavnSong, against track: RemoteTrack) -> Double {
        let wantedTitle = normalise(track.title)
        let foundTitle = normalise(song.title)
        guard !wantedTitle.isEmpty, !foundTitle.isEmpty else { return 0 }

        var total = 0.0
        if wantedTitle == foundTitle {
            total += 0.50
        } else if foundTitle.contains(wantedTitle) {
            total += 0.34
        } else if wantedTitle.contains(foundTitle) {
            total += 0.24
        } else {
            total += 0.18 * tokenOverlap(wantedTitle, foundTitle)
        }

        // Every artist named in the request, against every artist named in the answer: a
        // feature's name is part of the song, not decoration.
        total += 0.22 * tokenOverlap(normalise(track.artist), normalise(song.artist))

        let wantedAlbum = normalise(track.album)
        let foundAlbum = normalise(song.album)
        if !wantedAlbum.isEmpty, !foundAlbum.isEmpty {
            if wantedAlbum == foundAlbum {
                total += 0.20
            } else if foundAlbum.contains(wantedAlbum) || wantedAlbum.contains(foundAlbum) {
                total += 0.12
            }
        }

        if track.duration > 0, song.duration > 0 {
            let delta = abs(track.duration - song.duration)
            switch delta {
            case ..<3: total += 0.16
            case ..<8: total += 0.11
            case ..<20: total += 0.05
            case ..<40: total += 0.0
            default: total -= 0.15  // a different edit, or a different song
            }
        }

        // Read on the raw titles: `normalise` strips bracketed text, and "(Live)" is the
        // bracket that matters.
        let wantedRaw = track.title.lowercased()
        let foundRaw = song.title.lowercased()
        for version in versions where foundRaw.contains(version) && !wantedRaw.contains(version) {
            total -= 0.45
        }

        return max(0, min(1, total))
    }

    /// Lowercase, no bracketed qualifiers, no punctuation: "(From \"Aashiqui 2\")"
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
