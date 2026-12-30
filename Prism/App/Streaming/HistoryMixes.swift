import Foundation

/// One dated part of the account's YouTube Music history, as YouTube groups it ("Today",
/// "March 2026", "2024"...). The songs are in the order they were played.
struct HistorySection {
    let label: String
    let tracks: [RemoteTrack]
}

/// A song kept for a day's mix. Only what a Home row needs to show it and play it.
struct StoredSong: Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    let artwork: String?
    /// The record and its link. Optional: mixes saved before these were kept decode without them.
    var album: String? = nil
    var albumID: String? = nil
}

/// One of the day's mixes: a stretch of past listening, and its most played songs.
struct StoredMix: Codable, Hashable {
    let title: String
    let subtitle: String
    let songs: [StoredSong]
}

/// The mixes for one calendar day. They are made once, the first time the app opens that day.
struct DailyMixes: Codable {
    let day: String
    let mixes: [StoredMix]
}

/// Reads the account's history, page by page, into dated sections.
enum HistoryReader {
    /// Up to this many pages of history. Each page is a long list, so this covers years of listening.
    private static let pageLimit = 15

    /// `progress` is told how far through the pages the read is, from 0 to 1. A cancelled read throws.
    ///
    /// The first page must load, or there is nothing to show. A later page that fails ends the read and
    /// keeps every page before it: one bad page used to throw the whole history away, so the listening
    /// pages fell back to the phone's own small log.
    static func fetch(progress: (@Sendable (Double) -> Void)? = nil) async throws -> [HistorySection] {
        var sections: [HistorySection] = []
        var json = try await YouTubeAccount.browse(extra: ["browseId": YouTubeAccount.Page.history.browseID])
        var label = ""
        var songs = 0
        for page in 0..<pageLimit {
            try checkCancelled()
            progress?(Double(page) / Double(pageLimit))
            let found = shelves(in: json)
            let pageSongs = found.reduce(0) { $0 + $1.1.count }
            songs += pageSongs
            for (title, tracks) in found {
                if let title, !title.isEmpty { label = title }
                if !tracks.isEmpty { sections.append(HistorySection(label: label, tracks: tracks)) }
            }
            let token = continuation(in: json)
            Trace.mark("history: page \(page + 1), \(pageSongs) songs in \(found.count) shelves, next: \(token == nil ? "none" : "yes")")
            guard page < pageLimit - 1, let token else { break }
            do {
                json = try await YouTubeAccount.browse(extra: ["continuation": token])
            } catch {
                try checkCancelled()
                Trace.mark("history: page \(page + 2) failed, keeping \(songs) songs: \(error.localizedDescription.prefix(80))")
                break
            }
        }
        Trace.mark("history: \(sections.count) sections, \(songs) songs, labels \(sections.map(\.label).prefix(8).joined(separator: " | "))")
        return sections
    }

    /// Throws when the read has been cancelled. A cancelled request reports as a network error, so this is
    /// checked explicitly rather than trusting the error.
    private static func checkCancelled() throws {
        if Task.isCancelled { throw CancellationError() }
    }

    /// Each shelf with its title. Continuation pages carry no title, so the caller keeps the last one.
    static func shelves(in json: Any) -> [(String?, [RemoteTrack])] {
        var out: [(String?, [RemoteTrack])] = []
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let shelf = (dictionary["musicShelfRenderer"] ?? dictionary["musicShelfContinuation"]) as? [String: Any] {
                    out.append((titleText(shelf["title"]), InnerTube.parseTrackRenders(in: shelf)))
                    return
                }
                for value in dictionary.values { walk(value) }
            } else if let array = node as? [Any] {
                for value in array { walk(value) }
            }
        }
        walk(json)
        if out.isEmpty, let dictionary = json as? [String: Any] {
            // No shelves at all: the songs are read as one undated list.
            out = [(nil, InnerTube.parseTrackRenders(in: dictionary))]
        }
        return out
    }

    /// The token that loads the next page. A page carries several tokens (on the paging item, the
    /// shelf, and the chips and headers), and dictionary order is random, so the paging token is
    /// looked for first and the keys are visited in a fixed order. Following a chip's token used to
    /// return a different subset of history, which is why the read stopped short.
    static func continuation(in node: Any) -> String? {
        for marker in ["continuationItemRenderer", "nextContinuationData", "continuationCommand"] {
            if let token = token(under: marker, in: node) { return token }
        }
        return nil
    }

    private static func token(under marker: String, in node: Any) -> String? {
        if let dictionary = node as? [String: Any] {
            if let found = dictionary[marker], let token = tokenValue(found) { return token }
            for key in dictionary.keys.sorted() {
                if let value = dictionary[key], let token = token(under: marker, in: value) { return token }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let token = token(under: marker, in: value) { return token }
            }
        }
        return nil
    }

    private static func tokenValue(_ node: Any) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let endpoint = dictionary["continuationEndpoint"] as? [String: Any],
           let command = endpoint["continuationCommand"] as? [String: Any],
           let token = command["token"] as? String { return token }
        if let command = dictionary["continuationCommand"] as? [String: Any],
           let token = command["token"] as? String { return token }
        if let token = dictionary["continuation"] as? String { return token }
        if let token = dictionary["token"] as? String { return token }
        return nil
    }

    private static func titleText(_ node: Any?) -> String? {
        guard let dictionary = node as? [String: Any] else { return nil }
        if let text = dictionary["simpleText"] as? String { return text }
        if let runs = dictionary["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }
}

/// Turns a YouTube history label into the span of time it covers.
enum HistoryDates {
    private static let months = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december",
    ]

    static func span(for label: String, now: Date, calendar: Calendar) -> (start: Date, end: Date)? {
        let today = calendar.startOfDay(for: now)
        func day(_ n: Int) -> Date? { calendar.date(byAdding: .day, value: n, to: today) }

        switch label.trimmingCharacters(in: .whitespaces).lowercased() {
        case "today": return day(0).flatMap { start in day(1).map { (start, $0) } }
        case "yesterday": return day(-1).flatMap { start in day(0).map { (start, $0) } }
        case "this week": return day(-7).flatMap { start in day(1).map { (start, $0) } }
        case "last week": return day(-14).flatMap { start in day(-7).map { (start, $0) } }
        default: break
        }

        let parts = label.trimmingCharacters(in: .whitespaces).lowercased().split(separator: " ").map(String.init)
        let currentYear = calendar.component(.year, from: now)
        let currentMonth = calendar.component(.month, from: now)

        func monthNumber(_ word: String) -> Int? {
            guard word.count >= 3 else { return nil }
            return months.firstIndex { $0.hasPrefix(word) }.map { $0 + 1 }
        }

        if parts.count == 1, let year = Int(parts[0]), (1990...2100).contains(year) {
            return yearSpan(year, calendar)
        }
        if parts.count == 1, let month = monthNumber(parts[0]) {
            // A month on its own is the latest such month, so a month later in the year is last year's.
            let year = month <= currentMonth ? currentYear : currentYear - 1
            return monthSpan(year: year, month: month, calendar)
        }
        if parts.count == 2, let month = monthNumber(parts[0]), let year = Int(parts[1]), (1990...2100).contains(year) {
            return monthSpan(year: year, month: month, calendar)
        }
        return nil
    }

    private static func monthSpan(year: Int, month: Int, _ calendar: Calendar) -> (start: Date, end: Date)? {
        guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let end = calendar.date(byAdding: .month, value: 1, to: start) else { return nil }
        return (start, end)
    }

    private static func yearSpan(_ year: Int, _ calendar: Calendar) -> (start: Date, end: Date)? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        return (start, end)
    }
}

/// The mixes of a day: a few stretches of past listening, picked at random each day.
@MainActor
final class HistoryMixes: ObservableObject {
    static let shared = HistoryMixes()

    /// How far back from each target a song still counts as "from then".
    private static let halfWindowDays = 15
    /// How many mixes a day shows.
    private static let mixCount = 3
    /// Songs per mix.
    private static let songLimit = 20
    /// The stretches a mix can be drawn from, each a point in the past.
    private static let targets: [(title: String, component: Calendar.Component, value: Int)] = [
        ("1 week ago", .day, -7),
        ("1 month ago", .month, -1),
        ("3 months ago", .month, -3),
        ("6 months ago", .month, -6),
        ("1 year ago", .year, -1),
        ("2 years ago", .year, -2),
        ("3 years ago", .year, -3),
    ]

    @Published private(set) var mixes: [StoredMix] = []

    private let key = "prism.historyMixes.v1"
    private var lastAttempt: Date?
    private var loading = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let stored = try? JSONDecoder().decode(DailyMixes.self, from: data),
           stored.day == Self.dayKey(Date(), Calendar.current) {
            mixes = stored.mixes
        }
    }

    /// Makes today's mixes if they are not made yet. Does nothing once today's are kept, so the
    /// mixes change once a day, not on every visit to Home.
    func refreshIfNeeded() {
        let calendar = Calendar.current
        let now = Date()
        guard !loading, YouTubeAuth.isSignedIn || YouTubeSession.shared.isSignedIn else { return }
        if Self.dayKey(now, calendar) == storedDay() { return }
        // A failed or empty attempt waits a while before it asks again.
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < 600 { return }
        lastAttempt = now
        loading = true
        Task {
            defer { loading = false }
            do {
                let sections = try await HistoryReader.fetch()
                let built = Self.build(sections: sections, now: now, calendar: calendar)
                guard !built.isEmpty else {
                    Trace.mark("history mixes: nothing dated in \(sections.count) sections")
                    return
                }
                let day = Self.dayKey(now, calendar)
                let record = DailyMixes(day: day, mixes: built)
                if let data = try? JSONEncoder().encode(record) {
                    UserDefaults.standard.set(data, forKey: key)
                }
                mixes = built
                Trace.mark("history mixes: \(built.map(\.title).joined(separator: ", "))")
            } catch {
                Trace.mark("history mixes failed: \(error.localizedDescription.prefix(60))")
            }
        }
    }

    private func storedDay() -> String? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let stored = try? JSONDecoder().decode(DailyMixes.self, from: data) else { return nil }
        return stored.day
    }

    /// The mixes for a history: the random stretches of time that have songs in them, most played first.
    /// Pure, so it can be checked without the network.
    static func build(sections: [HistorySection], now: Date, calendar: Calendar) -> [StoredMix] {
        let dated: [(span: (start: Date, end: Date), tracks: [RemoteTrack])] = sections.compactMap { section in
            guard let span = HistoryDates.span(for: section.label, now: now, calendar: calendar) else { return nil }
            return (span, section.tracks)
        }
        guard !dated.isEmpty else { return [] }

        let today = calendar.startOfDay(for: now)
        var generator = SystemRandomNumberGenerator()
        let order = targets.shuffled(using: &generator)

        var result: [StoredMix] = []
        for target in order where result.count < mixCount {
            guard let center = calendar.date(byAdding: target.component, value: target.value, to: today),
                  let windowStart = calendar.date(byAdding: .day, value: -halfWindowDays, to: center),
                  let windowEnd = calendar.date(byAdding: .day, value: halfWindowDays, to: center) else { continue }

            var counts: [String: Int] = [:]
            var first: [String: (order: Int, track: RemoteTrack)] = [:]
            var seen = 0
            for entry in dated where entry.span.start < windowEnd && entry.span.end > windowStart {
                for track in entry.tracks {
                    counts[track.id, default: 0] += 1
                    if first[track.id] == nil {
                        first[track.id] = (seen, track)
                    }
                    seen += 1
                }
            }
            guard !counts.isEmpty else { continue }

            let songs = first.values
                .sorted { a, b in
                    let ca = counts[a.track.id] ?? 0
                    let cb = counts[b.track.id] ?? 0
                    return ca != cb ? ca > cb : a.order < b.order
                }
                .prefix(songLimit)
                .map { StoredSong(
                    id: $0.track.id,
                    title: $0.track.title,
                    artist: $0.track.artist,
                    artwork: $0.track.artworkURL?.absoluteString,
                    album: $0.track.album,
                    albumID: $0.track.albumID
                ) }

            result.append(StoredMix(
                title: "From " + target.title,
                subtitle: monthYear(center, calendar),
                songs: Array(songs)
            ))
        }
        return result
    }

    private static func dayKey(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func monthYear(_ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: date)
    }
}

extension StoredSong {
    /// The song as a Home row, played from its YouTube id.
    var homeItem: HomeItem {
        HomeItem(
            id: id,
            title: title,
            subtitle: artist,
            artworkURL: artwork.flatMap { URL(string: $0) },
            videoID: id,
            browseID: nil,
            album: album ?? "",
            albumID: albumID
        )
    }
}
