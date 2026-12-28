import Foundation

/// One thing that was played.
///
/// The numbers the app kept until now were a total and a run of recent ids — enough for a
/// headline, not enough for an answer. "Which artist did I actually listen to this month" and
/// "when do I listen" are questions about a log, so there is one: a small, capped, on-device
/// list of what was played, when, and for how long.
///
/// Nothing leaves the phone, and the file is capped rather than appended to for ever: a
/// listening history is a memory, not an archive, and two thousand plays is a season of them.
struct PlayEvent: Codable, Identifiable {
    let id: UUID
    let at: Date
    let title: String
    let artist: String
    let album: String
    var seconds: Double
    /// Where the cover, artist and album came from, when the song was streamed. Older plays, and
    /// local files, have none; the pages fall back to a plain panel for them.
    var artwork: String? = nil
    var artistID: String? = nil
    var albumID: String? = nil
}

/// The play log, and the sums over it.
///
/// **Not** main-actor isolated, and that is deliberate: `AppState` records a play and a
/// listening time from methods that are not isolated themselves, and a synchronous call into
/// an isolated object from one of those is a compile error — the one this file was, until the
/// build said so. Every caller is already on the main thread (a track starting, a pause, a
/// view body), so the annotation bought nothing and cost the build.
final class PlayLog: ObservableObject {
    static let shared = PlayLog()

    @Published private(set) var events: [PlayEvent] = [] {
        // A change to the log invalidates every sum made from it.
        didSet { memo.removeAll() }
    }

    /// Sums made from the log, kept until the log changes or the day does. The stats pages read the same
    /// sums several times a render, and each one walks the whole log.
    private var memo: [String: Any] = [:]
    private var memoDay: Date?

    private func memoized<T>(_ key: String, _ make: () -> T) -> T {
        let day = Calendar.current.startOfDay(for: Date())
        if memoDay != day {
            memo.removeAll()
            memoDay = day
        }
        if let hit = memo[key] as? T { return hit }
        let value = make()
        memo[key] = value
        return value
    }

    private let limit = 2000
    private let folder: URL
    private var file: URL { folder.appendingPathComponent("playlog.json") }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = support
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode([PlayEvent].self, from: data) {
            events = decoded
        }
    }

    // MARK: - Recording

    func recordPlay(of track: Track) {
        guard track.url.scheme != "prism-pending" else { return }
        events.insert(
            PlayEvent(
                id: UUID(),
                at: Date(),
                title: track.title,
                artist: track.artistKey,
                // A single's album is its own name. Stored as the album, not the "Unknown Album" placeholder,
                // so the album pages and stats can tell an album from a missing one.
                album: track.album.isEmpty ? track.title : track.album,
                seconds: 0,
                artwork: track.youTubeArtwork?.absoluteString,
                artistID: track.artistID,
                albumID: track.albumID
            ),
            at: 0
        )
        trim()
        save()
    }

    /// Adds listened seconds to the most recent play of this track, which is the row the
    /// pause is about.
    func recordListening(of track: Track, seconds: Double) {
        guard seconds > 1 else { return }
        guard let index = events.firstIndex(where: { $0.title == track.title && $0.artist == track.artistKey }) else {
            return
        }
        events[index].seconds += seconds
        save()
    }

    private func trim() {
        if events.count > limit { events.removeLast(events.count - limit) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - Sums

    /// One artist, album or song with the count behind it.
    struct Tally: Identifiable {
        let name: String
        let plays: Int
        let seconds: Double
        var id: String { name }
    }

    struct Summary {
        var totalSeconds: Double = 0
        var plays = 0
        var artists: [Tally] = []
        var albums: [Tally] = []
        var songs: [Tally] = []
        /// The last thirty days, oldest first: one number of seconds per day.
        var byDay: [(date: Date, seconds: Double)] = []
        /// Seconds per hour of the day, 0…23.
        var byHour: [Double] = Array(repeating: 0, count: 24)
        /// Days in a row with something played, ending today or yesterday.
        var streak = 0
    }

    /// The whole log.
    func summary() -> Summary {
        memoized("summary") { computeSummary() }
    }

    private func computeSummary() -> Summary {
        var result = Summary()
        result.totalSeconds = events.reduce(0) { $0 + $1.seconds }
        result.plays = events.count
        result.artists = tally(events, by: \.artist)
        result.albums = tally(events, by: \.album)
        result.songs = tally(events, by: \.title)
        result.byDay = days(events, back: 30)
        result.byHour = hours(events)
        result.streak = streak()
        return result
    }

    /// This calendar month, which is the unit a "rewind" is written in.
    func thisMonth(calendar: Calendar = .current) -> (events: [PlayEvent], summary: Summary) {
        memoized("month") { computeThisMonth(calendar: calendar) }
    }

    private func computeThisMonth(calendar: Calendar) -> (events: [PlayEvent], summary: Summary) {
        let now = Date()
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let month = events.filter { $0.at >= start }
        var summary = Summary()
        summary.totalSeconds = month.reduce(0) { $0 + $1.seconds }
        summary.plays = month.count
        summary.artists = tally(month, by: \.artist)
        summary.albums = tally(month, by: \.album)
        summary.songs = tally(month, by: \.title)
        summary.byDay = days(month, back: 31)
        summary.streak = streak()
        return (month, summary)
    }

    /// A named quarter — "this season", for the rewind the owner wants after the monthly one.
    func thisQuarter(calendar: Calendar = .current) -> (title: String, summary: Summary) {
        memoized("quarter") { computeThisQuarter(calendar: calendar) }
    }

    private func computeThisQuarter(calendar: Calendar) -> (title: String, summary: Summary) {
        let now = Date()
        let month = calendar.component(.month, from: now)
        let quarter = (month - 1) / 3
        let startMonth = quarter * 3 + 1
        var components = calendar.dateComponents([.year], from: now)
        components.month = startMonth
        components.day = 1
        let start = calendar.date(from: components) ?? now
        let name = quarterTitle(from: start, calendar: calendar)
        let inQuarter = events.filter { $0.at >= start }
        var summary = Summary()
        summary.totalSeconds = inQuarter.reduce(0) { $0 + $1.seconds }
        summary.plays = inQuarter.count
        summary.artists = tally(inQuarter, by: \.artist)
        summary.albums = tally(inQuarter, by: \.album)
        summary.songs = tally(inQuarter, by: \.title)
        summary.streak = streak()
        return (name, summary)
    }

    /// "January–March": the months, not the season, because half the world's seasons are the
    /// other way round and a rewind that says "Winter" in July is wrong for them.
    private func quarterTitle(from start: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMMM"
        guard let end = calendar.date(byAdding: .month, value: 2, to: start) else { return "" }
        return formatter.string(from: start) + "–" + formatter.string(from: end)
    }

    // MARK: - Bits

    private func tally(_ list: [PlayEvent], by key: KeyPath<PlayEvent, String>) -> [Tally] {
        var counts: [String: (plays: Int, seconds: Double)] = [:]
        for event in list {
            // Events recorded before the fix hold the placeholder; it counts as the title, like a single.
            let raw = event[keyPath: key]
            let name = raw == "Unknown Album" ? event.title : raw
            guard !name.isEmpty else { continue }
            var entry = counts[name] ?? (0, 0)
            entry.plays += 1
            entry.seconds += event.seconds
            counts[name] = entry
        }
        return counts
            .map { Tally(name: $0.key, plays: $0.value.plays, seconds: $0.value.seconds) }
            .sorted { left, right in
                if left.plays != right.plays { return left.plays > right.plays }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
    }

    private func days(_ list: [PlayEvent], back: Int, calendar: Calendar = .current) -> [(date: Date, seconds: Double)] {
        let today = calendar.startOfDay(for: Date())
        var buckets: [Date: Double] = [:]
        for event in list {
            let day = calendar.startOfDay(for: event.at)
            buckets[day, default: 0] += event.seconds
        }
        return (0..<back).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (day, buckets[day] ?? 0)
        }
    }

    /// A play with no measured seconds still happened; a day with plays is a day listened.
    private func hours(_ list: [PlayEvent], calendar: Calendar = .current) -> [Double] {
        var result = Array(repeating: 0.0, count: 24)
        for event in list {
            let hour = calendar.component(.hour, from: event.at)
            guard result.indices.contains(hour) else { continue }
            result[hour] += max(event.seconds, 1)
        }
        return result
    }

    /// Days in a row with something played, counting back from today. A day that has not
    /// started yet cannot break a streak, which is why yesterday is allowed to be the last one.
    private func streak(calendar: Calendar = .current) -> Int {
        let days = Set(events.map { calendar.startOfDay(for: $0.at) })
        guard !days.isEmpty else { return 0 }
        let today = calendar.startOfDay(for: Date())
        var cursor = today
        if !days.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return 0 }
            cursor = yesterday
        }
        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }
}
