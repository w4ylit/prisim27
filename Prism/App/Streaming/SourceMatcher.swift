import Foundation

/// Finds the audio for a catalogue row, and only plays it when it found the same recording.
///
/// YouTube Music is the catalogue: correct metadata, correct artwork, the whole library. Its
/// audio needs a signature transform and a PO token, which is a later tranche (see
/// `docs/STREAMING.md`). Until then a row is matched against a source that hands out a
/// directly playable URL.
///
/// The owner's instruction was to take the metadata the app already has — the title, the
/// artists, the record, the length that YouTube Music sent with the row — and compare it to
/// what JioSaavn returned, playing only the best hit. That is what happens here, and the third
/// version adds the two things the first two got wrong.
///
/// **The pool is every query's answer, not the first query's.** The rich query names the album
/// as well as the artist so the right record comes up; the plain one catches the releases whose
/// album field JioSaavn spells differently or not at all. Both are asked, both are scored, and
/// the best candidate across both wins.
///
/// **The artist is a gate, not a bonus.** Under the old weights an exact title plus an
/// exact-length answer from a *completely different singer* scored 0.66 — over the line — which
/// is how "the right song, the wrong version" kept happening. A different artist is a
/// different recording, so it is refused rather than outvoted, and the same goes for a length
/// that disagrees by more than a intro. A refused match falls back to YouTube Music's own
/// audio, which is the right answer for a track JioSaavn does not really have.
enum SourceMatcher {
    struct Match {
        let song: SaavnSong
        let score: Double
    }

    /// Below this, the match is a guess and is refused.
    static let minimumScore: Double = 0.62

    /// How close a runner-up has to be before the app stops claiming to know which one the
    /// listener meant. Two candidates this close are the same song from two editions — the
    /// album cut and the single, a re-release, a remaster JioSaavn files twice — and the owner's
    /// answer is not to pick silently: ask.
    static let ambiguity: Double = 0.06

    /// Words that name a different recording of the same song.
    private static let versions = [
        "live", "remix", "cover", "karaoke", "instrumental", "acoustic",
        "slowed", "reverb", "8d", "sped up", "nightcore", "tribute", "made famous",
        "unplugged", "reprise", "lofi", "lo-fi",
    ]

    /// The single answer this app would give without asking.
    static func bestMatch(for track: RemoteTrack) async -> SaavnSong? {
        guard let best = await ranked(for: track).first, best.score >= minimumScore else {
            Trace.mark(String(format: "match refused %.2f for %@", 0, String(track.title.prefix(20))))
            return nil
        }
        Trace.mark(String(format: "match %.2f %@", best.score, String(best.song.title.prefix(24))))
        return best.song
    }

    /// More than one recording this could be. Empty when there is nothing over the floor at
    /// all, and empty when one answer is clearly ahead — a question with an obvious answer is
    /// an interruption, not a choice.
    static func choices(for track: RemoteTrack) async -> [Match] {
        let ranked = await ranked(for: track)
        guard let best = ranked.first, best.score >= minimumScore else { return [] }
        let close = ranked.filter { $0.score >= minimumScore && best.score - $0.score <= ambiguity }
        guard close.count > 1 else { return [] }
        Trace.mark("match asks: \(close.count) for \(track.title.prefix(18))")
        return Array(close.prefix(4))
    }

    /// Every candidate both queries can offer, scored, best first.
    static func ranked(for track: RemoteTrack) async -> [Match] {
        // The queries are independent, so they are asked together rather than one after another.
        // The answers are merged in the order the queries are listed, so the ranking is the one
        // a sequential ask would have given.
        let terms = queries(for: track)
        let answers = await withTaskGroup(of: (Int, [SaavnSong]?).self) { group -> [[SaavnSong]?] in
            for (index, term) in terms.enumerated() {
                group.addTask { () async -> (Int, [SaavnSong]?) in
                    let found = try? await JioSaavn.search(term, limit: 25)
                    return (index, found)
                }
            }
            var results = [[SaavnSong]?](repeating: nil, count: terms.count)
            for await (index, found) in group { results[index] = found }
            return results
        }
        var candidates: [SaavnSong] = []
        var seen = Set<String>()
        for case let found? in answers {
            for song in found where seen.insert(song.id).inserted {
                candidates.append(song)
            }
        }
        guard !candidates.isEmpty else {
            Trace.mark("match: nothing for \(track.title.prefix(20))")
            return []
        }

        let ranked = candidates
            .compactMap { song -> Match? in
                guard let score = score(song, against: track) else { return nil }
                return Match(song: song, score: score)
            }
            .sorted { left, right in
                // A duration that agrees is the tie-break, because two rows with the same
                // title and the same artist are usually the same song at two lengths.
                if abs(left.score - right.score) > 0.02 { return left.score > right.score }
                return distance(left.song, track) < distance(right.song, track)
            }

        guard let best = ranked.first, best.score >= minimumScore else {
            Trace.mark(String(format: "match refused %.2f for %@", ranked.first?.score ?? 0, String(track.title.prefix(20))))
            return []
        }
        return ranked
    }

    /// The questions, richest first. Duplicates are cheap; a missed record is not.
    private static func queries(for track: RemoteTrack) -> [String] {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = searchable(track.artist)
        let album = searchable(track.album)
        guard !title.isEmpty else { return [] }

        var list: [String] = []
        let rich = [title, artist, album].filter { !$0.isEmpty }.joined(separator: " ")
        if !rich.isEmpty { list.append(rich) }
        let plain = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        if !plain.isEmpty, plain != rich { list.append(plain) }
        if artist.isEmpty || album.isEmpty {
            // Nothing else to narrow with: the title on its own is the only question left.
            if !list.contains(title) { list.append(title) }
        }
        return list
    }

    /// Words YouTube Music puts in a subtitle to say what kind of thing a row is. They are not
    /// names, and a query that carries them asks for a song nobody called that.
    private static let kindWords: Set<String> = [
        "song", "video", "album", "single", "ep", "playlist", "artist", "mixtape",
    ]

    /// A name with its kind segments removed: "Video · Artist" becomes "Artist". Only whole
    /// dot-separated segments are dropped, so a title or an artist that contains the word is
    /// left alone.
    static func searchable(_ text: String) -> String {
        text.components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !kindWords.contains($0.lowercased()) }
            .joined(separator: " · ")
    }

    /// 0…1, or nil when the candidate is a different recording. The gates are the point:
    /// a score can be high and still be the wrong song.
    static func score(_ song: SaavnSong, against track: RemoteTrack) -> Double? {
        let wantedTitle = normalise(track.title)
        let foundTitle = normalise(song.title)
        guard !wantedTitle.isEmpty, !foundTitle.isEmpty else { return nil }

        // ── Gate: the title has to be the same song.
        let titleExact = wantedTitle == foundTitle
        let titleContains = foundTitle.contains(wantedTitle) || wantedTitle.contains(foundTitle)
        let titleOverlap = tokenOverlap(wantedTitle, foundTitle)
        guard titleExact || titleContains || titleOverlap >= 0.6 else { return nil }

        // ── Gate: the artists have to agree. This is the one the old weights let through:
        // an exact title and an exact length from another singer outscored the floor.
        let wantedArtist = normalise(track.artist)
        let foundArtist = normalise(song.artist)
        // Half credit when the row names nobody: enough that a title and a length can still
        // carry a match, not enough to be a free pass. A row that names an artist against an
        // answer that names none cannot be confirmed, and is refused.
        var artistScore = 0.12
        if !wantedArtist.isEmpty {
            guard !foundArtist.isEmpty else { return nil }
            let overlap = tokenOverlap(wantedArtist, foundArtist)
            guard overlap >= 0.34 else { return nil }
            artistScore = 0.25 * overlap
        }

        // ── Gate: a length that disagrees by more than an intro is a different edit.
        var duration = 0.0
        if track.duration > 0, song.duration > 0 {
            let delta = abs(track.duration - song.duration)
            guard delta < 40 else { return nil }
            switch delta {
            case ..<3: duration = 0.08
            case ..<8: duration = 0.05
            case ..<20: duration = 0.02
            default: duration = 0.0
            }
        }

        var total = titleExact ? 0.55 : titleContains ? 0.42 : 0.30 * titleOverlap
        total += artistScore

        // The record, when both sides name it: a tie-break, not a reason to play.
        let wantedAlbum = normalise(track.album)
        let foundAlbum = normalise(song.album)
        if !wantedAlbum.isEmpty, !foundAlbum.isEmpty {
            if wantedAlbum == foundAlbum {
                total += 0.12
            } else if foundAlbum.contains(wantedAlbum) || wantedAlbum.contains(foundAlbum) {
                total += 0.07
            } else {
                total -= 0.04
            }
        }

        total += duration

        // Read on the raw titles: `normalise` strips bracketed text, and "(Live)" is the
        // bracket that matters.
        let wantedRaw = track.title.lowercased()
        let foundRaw = song.title.lowercased()
        for version in versions where foundRaw.contains(version) && !wantedRaw.contains(version) {
            total -= 0.45
        }

        return max(0, min(1, total))
    }

    /// How far apart two lengths are, for tie-breaking. Unknown lengths are equally far from
    /// everything, so they lose a tie to a candidate that agrees.
    private static func distance(_ song: SaavnSong, _ track: RemoteTrack) -> TimeInterval {
        guard track.duration > 0, song.duration > 0 else { return 600 }
        return abs(track.duration - song.duration)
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
        // " - Topic" is YouTube's own suffix on an artist channel, not part of the name.
        if result.hasSuffix(" - topic") { result.removeLast(" - topic".count) }
        for word in [
            "feat.", "feat", "ft.", "ft", "official", "video", "audio", "lyrics",
            "remastered", "remaster", "topic", "hd", "hq",
        ] {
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
