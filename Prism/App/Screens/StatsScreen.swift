import SwiftUI

/// What the phone knows about your listening.
///
/// The owner asked for a stats page behind the little circle at the top, for monthly rewinds
/// and later a quarterly one. Everything here is computed on the phone from `PlayLog`. Nothing
/// is uploaded, and nothing is invented: an empty log draws an empty state rather than zeroes
/// dressed up as data.
///
/// Drawn plain on purpose: flat panels, white and grey, no gradients, blur or shadows, so the
/// numbers are what you look at.
struct StatsScreen: View {
    @ObservedObject private var log = PlayLog.shared

    private var summary: PlayLog.Summary { log.summary() }
    /// The account's YouTube Music history, read when the phone has no play log of its own.
    @State private var history: [HistorySection] = []
    @State private var historyLoading = false
    @State private var historyLoadedAt: Date?
    @ObservedObject private var network = NetworkStatus.shared

    /// Signed in and online: the page is the account's YouTube Music history. Otherwise the phone's
    /// own play log, or the empty state when there is none.
    private var usesHistory: Bool { (YouTubeAuth.isSignedIn || YouTubeSession.shared.isSignedIn) && network.isOnline }
    private var month: (title: String, summary: PlayLog.Summary) {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMMM"
        return (formatter.string(from: Date()), log.thisMonth().summary)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                headline

                if usesHistory {
                    historyBody
                } else if log.events.isEmpty {
                    emptyState
                } else {
                    hero
                    HStack(alignment: .top, spacing: 12) {
                        monthRewind
                        quarterLine
                    }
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
                .font(Theme.display(28))
                .foregroundColor(Theme.textPrimary)
            Text("Worked out on this phone, from its own play log.")
                .font(Theme.micro(9))
                .tracking(0.6)
                .foregroundColor(Theme.textTertiary)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
            Text("Nothing has been played yet")
                .font(Theme.title(16))
                .foregroundColor(Theme.textPrimary)
            Text("Play something and this page fills in: the hours, the streak, the month's rewind, and what you came back to.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .panel(radius: Theme.corner)
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.listening(summary.totalSeconds))
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                Text("LISTENED SO FAR")
                    .font(Theme.micro(8))
                    .tracking(1.1)
                    .foregroundColor(Theme.textTertiary)
            }

            HStack(spacing: 8) {
                heroStat("Plays", "\(summary.plays)")
                heroStat("Artists", "\(summary.artists.count)")
                heroStat("Streak", summary.streak == 1 ? "1 day" : "\(summary.streak) days")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .panel(radius: Theme.corner)
    }

    private func heroStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(Theme.micro(8))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelLift)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - This month and quarter

    private var monthRewind: some View {
        card {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(month.title)
                Text(Fmt.listening(month.summary.totalSeconds))
                    .font(Theme.title(18))
                    .foregroundColor(Theme.textPrimary)

                if month.summary.plays == 0 {
                    Text("Nothing yet this month.")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textTertiary)
                } else {
                    rewindLine("Artist", month.summary.artists.first)
                    rewindLine("Record", month.summary.albums.first)
                    rewindLine("Song", month.summary.songs.first)
                }
            }
        }
    }

    @ViewBuilder
    private func rewindLine(_ label: String, _ tally: PlayLog.Tally?) -> some View {
        if let tally {
            VStack(alignment: .leading, spacing: 1) {
                Text(label.uppercased())
                    .font(Theme.micro(8))
                    .tracking(0.9)
                    .foregroundColor(Theme.textTertiary)
                Text(tally.name)
                    .font(Theme.title(13))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
            }
        }
    }

    /// The quarterly rewind, one rung up from the month.
    private var quarterLine: some View {
        let quarter = log.thisQuarter()
        return card {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(quarter.title.isEmpty ? "This quarter" : quarter.title)
                Text(quarter.summary.plays == 0 ? "Nothing yet" : Fmt.listening(quarter.summary.totalSeconds))
                    .font(Theme.title(18))
                    .foregroundColor(Theme.textPrimary)
                if let top = quarter.summary.artists.first {
                    Text(top.name)
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Charts

    /// Thirty days, oldest on the left. Heights are relative to the busiest day.
    private var thirtyDays: some View {
        let days = summary.byDay
        let peak = max(days.map(\.seconds).max() ?? 0, 1)
        return card {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Last 30 days")

                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(day.seconds > 0 ? Theme.textPrimary : Theme.panelLift)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(3, 56 * CGFloat(day.seconds / peak)))
                    }
                }
                .frame(height: 56, alignment: .bottom)

                HStack {
                    axisLabel("30 days ago")
                    Spacer(minLength: 0)
                    axisLabel("Today")
                }
            }
        }
    }

    /// When in the day, by hour.
    private var hoursOfDay: some View {
        let hours = summary.byHour
        let peak = max(hours.max() ?? 0, 1)
        return card {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("When you listen")

                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<24, id: \.self) { hour in
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(hours[hour] > 0 ? Theme.textPrimary : Theme.panelLift)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(2, 44 * CGFloat(hours[hour] / peak)))
                    }
                }
                .frame(height: 44, alignment: .bottom)

                HStack {
                    axisLabel("12 am")
                    Spacer(minLength: 0)
                    axisLabel("12 pm")
                    Spacer(minLength: 0)
                    axisLabel("11 pm")
                }
            }
        }
    }

    private func axisLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.micro(8))
            .tracking(0.6)
            .foregroundColor(Theme.textTertiary)
    }

    // MARK: - Top lists

    /// The top five, each with its rank and a bar sized against the first place.
    @ViewBuilder
    /// Reads the YouTube Music history when the page opens, and again once the last read is ten
    /// minutes old. Does nothing when signed out or offline.
    private func loadHistory() async {
        guard usesHistory, !historyLoading else { return }
        if let at = historyLoadedAt, Date().timeIntervalSince(at) < 600, !history.isEmpty { return }
        historyLoading = true
        Trace.mark("analytics: loading YouTube Music history")
        defer { historyLoading = false }
        do {
            history = try await HistoryReader.fetch()
            historyLoadedAt = Date()
            Trace.mark("analytics: \(history.flatMap(\.tracks).count) plays in \(history.count) sections")
        } catch {
            Trace.mark("analytics: history failed: \(error.localizedDescription.prefix(60))")
        }
    }

    /// Plays per artist and per song, counted from the YouTube Music history.
    private var historyTallies: (artists: [PlayLog.Tally], songs: [PlayLog.Tally]) {
        var artists: [String: (plays: Int, seconds: Double)] = [:]
        var songs: [String: (title: String, plays: Int, seconds: Double)] = [:]
        for track in history.flatMap(\.tracks) {
            var artist = artists[track.artist] ?? (0, 0)
            artist.plays += 1
            artist.seconds += track.duration
            artists[track.artist] = artist
            var song = songs[track.id] ?? ("\(track.title) · \(track.artist)", 0, 0)
            song.plays += 1
            song.seconds += track.duration
            songs[track.id] = song
        }
        func sorted(_ list: [PlayLog.Tally]) -> [PlayLog.Tally] {
            list.filter { !$0.name.isEmpty }
                .sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let artistList = artists.map { PlayLog.Tally(name: $0.key, plays: $0.value.plays, seconds: $0.value.seconds) }
        let songList = songs.values.map { PlayLog.Tally(name: $0.title, plays: $0.plays, seconds: $0.seconds) }
        return (sorted(artistList), sorted(songList))
    }

    /// The page when the phone has no play log: the account's YouTube Music history, ranked.
    private var historyBody: some View {
        let tallies = historyTallies
        return VStack(alignment: .leading, spacing: 16) {
            card {
                VStack(alignment: .leading, spacing: 6) {
                    sectionTitle("From YouTube Music history")
                    if history.isEmpty {
                        Text(historyLoading ? "Loading your history…" : "No YouTube Music history yet.")
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.textSecondary)
                    } else {
                        Text("\(history.flatMap(\.tracks).count) plays across \(history.count) periods.")
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.textSecondary)
                    }
                }
            }
            topList("Top artists", tallies.artists)
            topList("Top songs", tallies.songs)
        }
        .task(id: network.isOnline) { await loadHistory() }
    }

    @ViewBuilder
    private func topList(_ title: String, _ tallies: [PlayLog.Tally]) -> some View {
        if !tallies.isEmpty {
            let top = Array(tallies.prefix(5))
            let most = max(top.first?.plays ?? 1, 1)
            card {
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle(title)

                    ForEach(Array(top.enumerated()), id: \.element.id) { index, tally in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Theme.textSecondary)
                                    .frame(width: 22, alignment: .leading)
                                Text(tally.name)
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(Fmt.count(tally.plays, "play"))
                                    .font(Theme.mono(9))
                                    .foregroundColor(Theme.textSecondary)
                            }
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Theme.textPrimary.opacity(0.7))
                                    .frame(width: max(6, geo.size.width * CGFloat(tally.plays) / CGFloat(most)))
                            }
                            .frame(height: 4)
                        }
                    }
                }
            }
        } else {
            EmptyView()
        }
    }

    // MARK: - Shared pieces

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.micro(9))
            .tracking(0.9)
            .foregroundColor(Theme.textSecondary)
    }

    /// A plain panel: the same fill as every other card, no tint and no shadow.
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.cardPadding)
            .panel(radius: Theme.corner)
    }
}

/// The analytics page, opened straight from the chart circle on Home and Library.
struct AnalyticsSheet: View {
    @Environment(\.presentationMode) private var presentation

    var body: some View {
        NavigationView {
            StatsScreen()
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { presentation.wrappedValue.dismiss() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}
