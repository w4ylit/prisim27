import Foundation

/// A wrapped-style recap of a span of listening: the numbers and the top five of each kind. Built once
/// when it is asked for, and shown as a story. Nothing is kept.
struct Recap: Identifiable {
    let id = UUID()
    let start: Date
    let end: Date
    let plays: Int
    /// Minutes of music in the plays, from their song lengths. Zero when no length is known.
    let minutes: Int
    /// Days with a play. Only known from the phone's own log; nil for YouTube's periods.
    let activeDays: Int?
    let artists: [ListeningFacts.Entry]
    let songs: [ListeningFacts.Entry]
    let albums: [ListeningFacts.Entry]
    /// The start was counted by whole month, because the history keeps older listening by month.
    let wholeMonth: Bool
}

enum RecapBuilder {
    /// The recap for these plays, or nil when there are none.
    static func make(start: Date, end: Date, plays: [ListeningPlay], wholeMonth: Bool) -> Recap? {
        guard !plays.isEmpty else { return nil }
        let days = Set(plays.compactMap(\.day)).count
        return Recap(
            start: start,
            end: end,
            plays: plays.count,
            minutes: Int(plays.reduce(0) { $0 + $1.duration } / 60),
            activeDays: days > 0 ? days : nil,
            artists: ListeningFacts.top(.artists, plays: plays, limit: 5),
            songs: ListeningFacts.top(.songs, plays: plays, limit: 5),
            albums: ListeningFacts.top(.albums, plays: plays, limit: 5),
            wholeMonth: wholeMonth
        )
    }
}
