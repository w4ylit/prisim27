import Foundation

/// One play, as the listening pages count it. It comes from the account's YouTube Music history, or
/// from the phone's own play log.
struct ListeningPlay: Hashable {
    let title: String
    let artist: String
    let album: String
    /// Seconds of the song. Zero when it is not known.
    let duration: TimeInterval
    let artwork: String?
    let artistID: String?
    let albumID: String?
    /// The day of the play. The phone's own log knows it; YouTube's history gives only a period.
    let day: Date?

    init(track: RemoteTrack) {
        title = track.title
        artist = track.artist
        album = track.album
        duration = track.duration
        artwork = track.artworkURL?.absoluteString
        artistID = track.artistID
        albumID = track.albumID
        day = nil
    }

    init(event: PlayEvent, calendar: Calendar = .current) {
        title = event.title
        artist = event.artist
        // Older events hold the "Unknown Album" placeholder; a single's album is its own title.
        album = event.album == "Unknown Album" ? event.title : event.album
        duration = event.seconds
        artwork = event.artwork
        artistID = event.artistID
        albumID = event.albumID
        day = calendar.startOfDay(for: event.at)
    }
}

/// The account's YouTube Music history, read once and kept for the listening pages and the recap.
///
/// YouTube groups the history by period ("Today", "March 2026", "2024"). Each period keeps the span
/// of time its label names, so a range can be cut from it. Within a period the songs have no dates.
@MainActor
final class ListeningHistory: ObservableObject {
    static let shared = ListeningHistory()

    struct Period {
        let start: Date
        let end: Date
        /// False when the label could not be read as a date. Such a period is kept for totals only.
        let dated: Bool
        let plays: [ListeningPlay]
    }

    @Published private(set) var periods: [Period] = []
    /// How far through the read is, from 0 to 1.
    @Published private(set) var progress: Double = 0
    @Published private(set) var isReading = false
    private var readAt: Date?

    /// Signed in, in either way the app signs in.
    static var signedIn: Bool { YouTubeSession.shared.isSignedIn || YouTubeAuth.isSignedIn }

    /// Reads the history. Within ten minutes of the last read it does nothing, unless forced. A failed
    /// read keeps what was there and is tried again next time.
    func refresh(force: Bool = false, onProgress: (@Sendable (Double) -> Void)? = nil) async {
        guard Self.signedIn else { return }
        if !force, let readAt, Date().timeIntervalSince(readAt) < 600, !periods.isEmpty { return }
        isReading = true
        progress = 0
        defer { isReading = false }
        do {
            let sections = try await HistoryReader.fetch { [weak self] fraction in
                Task { @MainActor in self?.progress = fraction }
                onProgress?(fraction)
            }
            let now = Date()
            let calendar = Calendar.current
            periods = sections.map { section in
                let plays = section.tracks.map { ListeningPlay(track: $0) }
                if let span = HistoryDates.span(for: section.label, now: now, calendar: calendar) {
                    return Period(start: span.start, end: span.end, dated: true, plays: plays)
                }
                return Period(start: .distantPast, end: .distantPast, dated: false, plays: plays)
            }
            readAt = now
            progress = 1
            Trace.mark("history: \(periods.count) periods, \(periods.reduce(0) { $0 + $1.plays.count }) plays")
        } catch {
            Trace.mark("history: read stopped: \(error.localizedDescription.prefix(60))")
        }
    }

    /// Every play in the history, for ranking. Empty until the history has been read.
    var allPlays: [ListeningPlay] {
        periods.flatMap(\.plays)
    }

    /// The first listen on the account's YouTube Music history. A recap cannot start before it.
    ///
    /// YouTube dates older listening only by month or year, so this is the first day of the oldest period
    /// that has a date. Signed out, it is the first play in the phone's own log.
    var earliest: Date? {
        if Self.signedIn, !periods.isEmpty {
            return periods.filter(\.dated).map(\.start).min()
        }
        return PlayLog.shared.events.last.map { Calendar.current.startOfDay(for: $0.at) }
    }

    /// The plays from `start` (its whole day) up to but not including `end`.
    ///
    /// Signed in, this is the history. A period that starts before `start` is cut at the day when the
    /// phone's own log reaches back that far; otherwise the whole period is counted, and `wholeMonth`
    /// says so. Signed out, it is the phone's own log.
    func plays(from start: Date, to end: Date) -> (plays: [ListeningPlay], wholeMonth: Bool) {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: start)
        let logged = PlayLog.shared.events

        guard Self.signedIn, !periods.isEmpty else {
            let plays = logged.filter { $0.at >= from && $0.at < end }.map { ListeningPlay(event: $0) }
            return (plays, false)
        }

        let logCovers = (logged.last?.at ?? .distantFuture) <= from
        var plays: [ListeningPlay] = []
        var wholeMonth = false
        for period in periods where period.dated && period.end > from && period.start < end {
            if period.start < from {
                if logCovers {
                    plays += logged
                        .filter { $0.at >= from && $0.at < period.end }
                        .map { ListeningPlay(event: $0) }
                } else {
                    plays += period.plays
                    wholeMonth = true
                }
            } else {
                plays += period.plays
            }
        }
        return (plays, wholeMonth)
    }
}
