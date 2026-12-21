import SwiftUI

/// What the phone knows about your listening.
///
/// The owner asked for a stats page behind the little circle at the top, for monthly rewinds
/// and later a quarterly one. This is the shape the reference app uses and the one that can
/// be answered from a play log: a headline, this month's rewind, the last thirty days, the
/// hours you listen at, and the artists, records and songs that came out on top.
///
/// Everything here is computed on the phone from `PlayLog`. Nothing is uploaded, and nothing
/// here is invented: an empty log draws an empty state rather than zeroes dressed up as data.
struct StatsScreen: View {
    @ObservedObject private var log = PlayLog.shared
    @Environment(\.presentationMode) private var presentation

    private var summary: PlayLog.Summary { log.summary() }
    private var month: (title: String, summary: PlayLog.Summary) {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMMM"
        return (formatter.string(from: now), log.thisMonth().summary)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                headline

                if log.events.isEmpty {
                    emptyState
                } else {
                    numbers
                    monthRewind
                    quarterLine
                    thirtyDays
                    hoursOfDay
                    topList("Top artists", summary.artists)
                    topList("Top albums", summary.albums)
                    topList("Top songs", summary.songs)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 6)
        }
        .bottomContentInset(breath: 20)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Listening")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Headline

    private var headline: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Your listening")
                .font(Theme.display(26))
                .foregroundColor(Theme.textPrimary)
            Text("Worked out on this phone, from its own play log.")
                .font(Theme.micro(9))
                .tracking(0.6)
                .foregroundColor(Theme.textTertiary)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "chart.bar")
                .font(.system(size: 22, weight: .regular))
                .foregroundColor(Theme.textTertiary)
            Text("Nothing has been played yet")
                .font(Theme.title(15))
                .foregroundColor(Theme.textPrimary)
            Text("Play something and this page fills in: the hours, the streak, the month's rewind, and what you came back to.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    // MARK: - Numbers

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Fmt.listening(summary.totalSeconds))
                .font(.system(size: 40, weight: .bold))
                .foregroundColor(Theme.textPrimary)

            HStack(spacing: 10) {
                stat("Plays", "\(summary.plays)")
                stat("Artists", "\(summary.artists.count)")
                stat("Streak", summary.streak == 1 ? "1 day" : "\(summary.streak) days")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Theme.textPrimary)
            Text(label.uppercased())
                .font(Theme.micro(8))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - This month

    private var monthRewind: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.title)
                    .font(Theme.title(16))
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 0)
                Text(Fmt.listening(month.summary.totalSeconds))
                    .font(Theme.mono(11))
                    .foregroundColor(Theme.accent)
            }

            if month.summary.plays == 0 {
                Text("Nothing yet this month.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            } else {
                rewindLine("Most played artist", month.summary.artists.first)
                rewindLine("Most played record", month.summary.albums.first)
                rewindLine("Most played song", month.summary.songs.first)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    @ViewBuilder
    private func rewindLine(_ label: String, _ tally: PlayLog.Tally?) -> some View {
        if let tally {
            VStack(alignment: .leading, spacing: 1) {
                Text(label.uppercased())
                    .font(Theme.micro(8))
                    .tracking(0.9)
                    .foregroundColor(Theme.textTertiary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(tally.name)
                        .font(Theme.title(14))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Fmt.count(tally.plays, "play"))
                        .font(Theme.mono(9))
                        .foregroundColor(Theme.textTertiary)
                }
            }
        }
    }

    /// The quarterly rewind, one rung up from the month. The owner said "we'll see for the
    /// rewinds"; the sum was already here, so the line is too.
    private var quarterLine: some View {
        let quarter = log.thisQuarter()
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(quarter.title.isEmpty ? "This quarter".uppercased() : quarter.title)
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(Theme.textTertiary)
                Text(quarter.summary.plays == 0 ? "Nothing yet" : Fmt.listening(quarter.summary.totalSeconds))
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
            }
            Spacer(minLength: 0)
            if let top = quarter.summary.artists.first {
                Text(top.name)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    // MARK: - Charts

    /// Thirty days, oldest on the left. Heights are relative to the busiest day, which is the
    /// only scale that makes a quiet week visible.
    private var thirtyDays: some View {
        let days = summary.byDay
        let peak = max(days.map(\.seconds).max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Last 30 days")
                .font(Theme.micro(9))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)

            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(day.seconds > 0 ? Theme.accent.opacity(0.85) : Theme.panelLift)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, 46 * CGFloat(day.seconds / peak)))
                }
            }
            .frame(height: 46, alignment: .bottom)

            HStack {
                axisLabel("30 days ago")
                Spacer(minLength: 0)
                axisLabel("Today")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    /// When in the day, which is the one chart that changes what you do with the answer.
    private var hoursOfDay: some View {
        let hours = summary.byHour
        let peak = max(hours.max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("When you listen")
                .font(Theme.micro(9))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)

            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<24, id: \.self) { hour in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(hours[hour] > 0 ? Theme.textSecondary.opacity(0.8) : Theme.panelLift)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, 36 * CGFloat(hours[hour] / peak)))
                }
            }
            .frame(height: 36, alignment: .bottom)

            HStack {
                axisLabel("12 am")
                Spacer(minLength: 0)
                axisLabel("12 pm")
                Spacer(minLength: 0)
                axisLabel("11 pm")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .panel(radius: Theme.corner)
    }

    /// An axis label. `tracking` on a `Text` is iOS 13; on an `HStack` it is iOS 16, which is
    /// what the build said when the three words were styled as a row.
    private func axisLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.micro(8))
            .tracking(0.6)
            .foregroundColor(Theme.textTertiary)
    }

    // MARK: - Top lists

    @ViewBuilder
    private func topList(_ title: String, _ tallies: [PlayLog.Tally]) -> some View {
        if !tallies.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(Theme.textTertiary)

                ForEach(Array(tallies.prefix(5).enumerated()), id: \.element.id) { index, tally in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(Theme.mono(10))
                            .foregroundColor(Theme.textTertiary)
                            .frame(width: 14, alignment: .leading)
                        Text(tally.name)
                            .font(Theme.body(13))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Text(Fmt.count(tally.plays, "play"))
                            .font(Theme.mono(9))
                            .foregroundColor(Theme.textTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .panel(radius: Theme.corner)
        }
    }
}
