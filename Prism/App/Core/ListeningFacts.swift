import Foundation

/// The chips across the top of the Listening page. Recap is the whole picture; the other three each
/// show one card of fun facts and their top five.
enum ListeningChip: String, CaseIterable, Identifiable {
    case recap, songs, albums, artists

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recap: return "Recap"
        case .songs: return "Songs"
        case .albums: return "Albums"
        case .artists: return "Artists"
        }
    }
}

/// One card of fun facts. Kept on the phone, so the card reads the same until it is a day old.
struct ListeningFact: Codable, Equatable {
    /// The small label above the headline, like "LONGEST RUN".
    let kicker: String
    /// The big line on the front of the card.
    let headline: String
    /// The line on the back of the card.
    let detail: String
    /// The picture behind the card: the artist's photo, or the cover of the song or album.
    let imageURL: String?
}

/// Makes the chip cards from the play log, and keeps each one for a day.
///
/// A chip shows the card it made when it was first opened. Opening the page again within the day
/// shows the same card. After a day the next opening draws a new one, at random from the facts the
/// log supports. Nothing is made up: every number and name comes from the log.
enum ListeningFacts {
    /// How long a card holds after it is made.
    static let lifetime: TimeInterval = 24 * 60 * 60

    /// One artist, album or song, with what the log says about it.
    struct Entry: Identifiable {
        let id: String
        let name: String
        let subtitle: String
        let plays: Int
        let artwork: String?
        let artistID: String?
    }

    // MARK: - The card

    /// The card for a chip. Returns the held card while it is under a day old; otherwise draws a new
    /// one and holds that. nil when the log has nothing for the chip yet.
    /// `plays` is what the chip ranks; `dated` is the phone's own log, the only part that knows the days,
    /// which the streak facts need.
    static func fact(for chip: ListeningChip, plays: [ListeningPlay], dated: [ListeningPlay], now: Date = Date()) async -> ListeningFact? {
        guard chip != .recap else { return nil }
        if let held = held(chip), now.timeIntervalSince(held.madeAt) < lifetime {
            return held.fact
        }
        guard let pick = candidates(for: chip, plays: plays, dated: dated).randomElement() else { return nil }

        var fact = pick.fact
        // The artist's own photograph, when the page of the artist can be read. The cover is the fallback.
        if let channel = pick.artistID,
           let artist = try? await YTArtist.page(browseID: channel),
           let photo = artist.artworkURL {
            fact = ListeningFact(kicker: fact.kicker, headline: fact.headline, detail: fact.detail, imageURL: photo.absoluteString)
        }
        save(Stored(madeAt: now, fact: fact), for: chip)
        return fact
    }

    // MARK: - The top five

    /// The same entries with each artist's own photograph, read from the artist's page in parallel.
    /// An artist with no photo, or no page, keeps no artwork. The list is shown first and this follows.
    static func withArtistPhotos(_ entries: [Entry]) async -> [Entry] {
        let photos: [String: String] = await withTaskGroup(of: (String, String?).self) { group in
            for entry in entries {
                guard let channel = entry.artistID else { continue }
                group.addTask {
                    let url = try? await YTArtist.page(browseID: channel)
                    return (entry.id, url?.artworkURL?.absoluteString)
                }
            }
            var found: [String: String] = [:]
            for await (id, url) in group {
                if let url { found[id] = url }
            }
            return found
        }
        return entries.map { entry in
            guard let url = photos[entry.id] else { return entry }
            return Entry(id: entry.id, name: entry.name, subtitle: entry.subtitle, plays: entry.plays,
                         artwork: url, artistID: entry.artistID)
        }
    }

    /// The most played entries for a chip, most played first.
    static func top(_ chip: ListeningChip, plays: [ListeningPlay], limit: Int = 5) -> [Entry] {
        let groups = grouped(chip, plays: plays)
        return Array(groups.prefix(limit)).map { $0.entry }
    }

    // MARK: - Facts

    private struct Candidate {
        let fact: ListeningFact
        var artistID: String? = nil
    }

    private static func candidates(for chip: ListeningChip, plays: [ListeningPlay], dated: [ListeningPlay]) -> [Candidate] {
        let groups = grouped(chip, plays: plays)
        guard let first = groups.first else { return [] }
        let calendar = Calendar.current
        let total = max(plays.count, 1)
        var result: [Candidate] = []

        // Streaks: the longest run of days in a row, for the artists, songs or albums that have one.
        // Only the phone's own log has days, so only it can make these.
        let streaks = grouped(chip, plays: dated)
            .map { (group: $0, run: longestRun($0.days, calendar: calendar)) }
            .filter { $0.run >= 2 }
            .sorted { $0.run != $1.run ? $0.run > $1.run : $0.group.entry.name < $1.group.entry.name }
        for (group, run) in streaks.prefix(3) {
            let name = group.entry.name
            let headline: String
            switch chip {
            case .artists: headline = "You've listened to \(name) for \(run) days non-stop!"
            case .songs: headline = "You played \(name) \(run) days non-stop"
            case .albums, .recap: headline = "\(name) held your attention \(run) days in a row"
            }
            result.append(Candidate(
                fact: ListeningFact(
                    kicker: "LONGEST RUN",
                    headline: headline,
                    detail: "\(Fmt.count(group.entry.plays, "play")), on \(run) days in a row.",
                    imageURL: group.entry.artwork
                ),
                artistID: chip == .artists ? group.entry.artistID : nil
            ))
        }

        // The number one: its share of everything in the log.
        let share = Int((Double(first.entry.plays) / Double(total) * 100).rounded())
        result.append(Candidate(
            fact: ListeningFact(
                kicker: "YOUR NUMBER ONE",
                headline: "\(first.entry.name) took \(share)% of your plays",
                detail: "\(first.entry.plays) of \(total) plays\(sinceClause(first.firstPlay)).",
                imageURL: first.entry.artwork
            ),
            artistID: chip == .artists ? first.entry.artistID : nil
        ))

        // Comebacks: the entry you returned to on the most separate days.
        if let back = groups.max(by: { $0.days.count < $1.days.count }), back.days.count >= 3 {
            result.append(Candidate(
                fact: ListeningFact(
                    kicker: "COMEBACK",
                    headline: "You came back to \(back.entry.name) on \(back.days.count) different days",
                    detail: "\(Fmt.count(back.entry.plays, "play")) in all\(sinceClause(back.firstPlay)).",
                    imageURL: back.entry.artwork
                ),
                artistID: chip == .artists ? back.entry.artistID : nil
            ))
        }

        // Variety: how many different ones there have been.
        if groups.count >= 2 {
            let noun: String
            switch chip {
            case .artists: noun = "artists"
            case .songs: noun = "songs"
            case .albums, .recap: noun = "albums"
            }
            result.append(Candidate(
                fact: ListeningFact(
                    kicker: "VARIETY",
                    headline: "\(groups.count) different \(noun) so far",
                    detail: "\(first.entry.name) leads, with \(Fmt.count(first.entry.plays, "play")).",
                    imageURL: first.entry.artwork
                ),
                artistID: chip == .artists ? first.entry.artistID : nil
            ))
        }

        return result
    }

    // MARK: - Grouping

    private struct Group {
        var entry: Entry
        var days: Set<Date> = []
        var firstPlay: Date
    }

    /// Plays grouped for a chip, most played first, then by name.
    private static func grouped(_ chip: ListeningChip, plays: [ListeningPlay]) -> [Group] {
        guard chip != .recap else { return [] }
        let calendar = Calendar.current
        var table: [String: Group] = [:]
        for play in plays {
            let (key, name, subtitle) = label(for: play, chip: chip)
            var group = table[key] ?? Group(
                entry: Entry(id: key, name: name, subtitle: subtitle, plays: 0, artwork: nil, artistID: nil),
                firstPlay: play.day ?? .distantFuture
            )
            group.entry = Entry(
                id: key,
                name: name,
                subtitle: subtitle,
                plays: group.entry.plays + 1,
                // Artists show no artwork until their own photo is read: a track's cover is an album's.
                artwork: chip == .artists ? nil : (play.artwork ?? group.entry.artwork),
                artistID: play.artistID ?? group.entry.artistID
            )
            if let day = play.day {
                group.days.insert(calendar.startOfDay(for: day))
                group.firstPlay = min(group.firstPlay, day)
            }
            table[key] = group
        }
        return table.values.sorted {
            $0.entry.plays != $1.entry.plays
                ? $0.entry.plays > $1.entry.plays
                : $0.entry.name.localizedStandardCompare($1.entry.name) == .orderedAscending
        }
    }

    private static func label(for play: ListeningPlay, chip: ListeningChip) -> (key: String, name: String, subtitle: String) {
        switch chip {
        case .albums:
            // A play with no album name is a single, whose album is its own name.
            let name = play.album.isEmpty ? play.title : play.album
            return (name + "\u{1}" + play.artist, name, play.artist)
        case .songs:
            return (play.title + "\u{1}" + play.artist, play.title, play.artist)
        default:
            return (play.artist, play.artist, "")
        }
    }

    /// The longest stretch of consecutive days in a set of start-of-day dates.
    private static func longestRun(_ days: Set<Date>, calendar: Calendar) -> Int {
        var best = 0
        var run = 0
        var previous: Date?
        for day in days.sorted() {
            if let previous, calendar.dateComponents([.day], from: previous, to: day).day == 1 {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = day
        }
        return best
    }

    /// " since 3 March 2026", or nothing when the plays have no day (YouTube's history gives periods).
    private static func sinceClause(_ date: Date) -> String {
        date == .distantFuture ? "" : " since " + shortDate(date)
    }

    private static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    // MARK: - Holding a card

    private struct Stored: Codable {
        let madeAt: Date
        let fact: ListeningFact
    }

    private static func held(_ chip: ListeningChip) -> Stored? {
        guard let data = UserDefaults.standard.data(forKey: key(chip)) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    private static func save(_ stored: Stored, for chip: ListeningChip) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: key(chip))
    }

    private static func key(_ chip: ListeningChip) -> String {
        "prism.listeningFact.\(chip.rawValue)"
    }
}
