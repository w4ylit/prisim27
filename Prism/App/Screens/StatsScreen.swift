import SwiftUI

/// The colours the listening page is drawn with. Each section takes one, so the page reads as a
/// set of coloured cards rather than one grey column.
enum ListeningPalette {
    static let colors: [Color] = [
        Color(red: 1.00, green: 0.36, blue: 0.55),   // pink
        Color(red: 1.00, green: 0.62, blue: 0.25),   // orange
        Color(red: 0.98, green: 0.84, blue: 0.30),   // yellow
        Color(red: 0.35, green: 0.85, blue: 0.62),   // mint
        Color(red: 0.30, green: 0.74, blue: 0.97),   // sky
        Color(red: 0.58, green: 0.46, blue: 1.00),   // violet
    ]

    static func at(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }

    /// Night is violet, morning orange, afternoon yellow, evening pink.
    static func dayPart(_ hour: Int) -> Color {
        switch hour {
        case 0..<6: return at(5)
        case 6..<12: return at(1)
        case 12..<18: return at(2)
        default: return at(0)
        }
    }
}

/// What the phone knows about your listening.
///
/// The owner asked for a stats page behind the little circle at the top, for monthly rewinds
/// and later a quarterly one. Everything here is computed on the phone from `PlayLog`. Nothing
/// is uploaded, and nothing is invented: an empty log draws an empty state rather than zeroes
/// dressed up as data.
struct StatsScreen: View {
    @ObservedObject private var log = PlayLog.shared
    @Environment(\.presentationMode) private var presentation

    private var summary: PlayLog.Summary { log.summary() }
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

                if log.events.isEmpty {
                    emptyState
                } else {
                    hero
                    HStack(alignment: .top, spacing: 12) {
                        monthRewind
                        quarterLine
                    }
                    thirtyDays
                    hoursOfDay
                    topList("Top artists", summary.artists, tint: 0)
                    topList("Top albums", summary.albums, tint: 2)
                    topList("Top songs", summary.songs, tint: 4)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 6)
        }
        .bottomContentInset(breath: 20)
        .background(DriftingBackground())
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
                .foregroundColor(ListeningPalette.at(0))
            Text("Nothing has been played yet")
                .font(Theme.title(16))
                .foregroundColor(Theme.textPrimary)
            Text("Play something and this page fills in: the hours, the streak, the month's rewind, and what you came back to.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            LinearGradient(
                colors: [ListeningPalette.at(0).opacity(0.28), ListeningPalette.at(5).opacity(0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .panel(radius: Theme.corner)
    }

    // MARK: - Hero

    /// The headline numbers on a full gradient, so the top of the page is the first thing with colour.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.listening(summary.totalSeconds))
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(.white)
                Text("LISTENED SO FAR")
                    .font(Theme.micro(8))
                    .tracking(1.1)
                    .foregroundColor(.white.opacity(0.85))
            }

            HStack(spacing: 8) {
                heroStat("Plays", "\(summary.plays)")
                heroStat("Artists", "\(summary.artists.count)")
                heroStat("Streak", summary.streak == 1 ? "1 day" : "\(summary.streak) days")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            LinearGradient(
                colors: [ListeningPalette.at(5), ListeningPalette.at(0), ListeningPalette.at(1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .shadow(color: ListeningPalette.at(0).opacity(0.35), radius: 16, y: 8)
    }

    private func heroStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(Theme.micro(8))
                .tracking(0.9)
                .foregroundColor(.white.opacity(0.8))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.2))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Cards

    /// A card with a soft wash of one palette colour.
    private func tintedCard<Content: View>(_ tint: Color, @ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
        return content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.cardPadding)
            .background(
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(
                        shape.fill(
                            LinearGradient(
                                colors: [tint.opacity(0.30), tint.opacity(0.05)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    )
            )
            .overlay(shape.strokeBorder(tint.opacity(0.35), lineWidth: 1))
            .shadow(color: tint.opacity(0.18), radius: 10, y: 4)
    }

    // MARK: - This month and quarter

    private var monthRewind: some View {
        tintedCard(ListeningPalette.at(3)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(month.title.uppercased())
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(ListeningPalette.at(3))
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
        return tintedCard(ListeningPalette.at(4)) {
            VStack(alignment: .leading, spacing: 10) {
                Text((quarter.title.isEmpty ? "This quarter" : quarter.title).uppercased())
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(ListeningPalette.at(4))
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

    /// Thirty days, oldest on the left. Heights are relative to the busiest day, and each day
    /// that was listened to takes its colour from the palette in turn.
    private var thirtyDays: some View {
        let days = summary.byDay
        let peak = max(days.map(\.seconds).max() ?? 0, 1)
        return tintedCard(ListeningPalette.at(1)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("LAST 30 DAYS")
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(ListeningPalette.at(1))

                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(day.seconds > 0
                                  ? AnyShapeStyle(ListeningPalette.at(index))
                                  : AnyShapeStyle(Theme.panelLift))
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

    /// When in the day, coloured by the part of the day it falls in.
    private var hoursOfDay: some View {
        let hours = summary.byHour
        let peak = max(hours.max() ?? 0, 1)
        return tintedCard(ListeningPalette.at(5)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("WHEN YOU LISTEN")
                    .font(Theme.micro(9))
                    .tracking(0.9)
                    .foregroundColor(ListeningPalette.at(5))

                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<24, id: \.self) { hour in
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(hours[hour] > 0
                                  ? AnyShapeStyle(ListeningPalette.dayPart(hour))
                                  : AnyShapeStyle(Theme.panelLift))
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

    /// The top five, each with a coloured rank and a bar sized against the first place.
    @ViewBuilder
    private func topList(_ title: String, _ tallies: [PlayLog.Tally], tint: Int) -> some View {
        if !tallies.isEmpty {
            let top = Array(tallies.prefix(5))
            let most = max(top.first?.plays ?? 1, 1)
            tintedCard(ListeningPalette.at(tint)) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title.uppercased())
                        .font(Theme.micro(9))
                        .tracking(0.9)
                        .foregroundColor(ListeningPalette.at(tint))

                    ForEach(Array(top.enumerated()), id: \.element.id) { index, tally in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.black.opacity(0.8))
                                    .frame(width: 22, height: 22)
                                    .background(
                                        Circle().fill(
                                            LinearGradient(
                                                colors: [ListeningPalette.at(tint + index), ListeningPalette.at(tint + index).opacity(0.6)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                    )
                                    .shadow(color: ListeningPalette.at(tint + index).opacity(0.5), radius: 6, y: 2)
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
                                    .fill(ListeningPalette.at(tint + index).opacity(0.85))
                                    .frame(width: max(6, geo.size.width * CGFloat(tally.plays) / CGFloat(most)))
                            }
                            .frame(height: 4)
                        }
                    }
                }
            }
        }
    }
}

/// Soft colour blobs that drift slowly behind the page, the way BitChord's replay page is drawn.
/// They are plain radial gradients, not a blur, so they stay cheap to draw every frame.
struct DriftingBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                ZStack {
                    Theme.background
                    ForEach(0..<4, id: \.self) { index in
                        let phase = time * 0.09 + Double(index) * 1.6
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [ListeningPalette.at(index).opacity(0.40), ListeningPalette.at(index).opacity(0)],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: 180
                                )
                            )
                            .frame(width: 360, height: 360)
                            .offset(
                                x: CGFloat(cos(phase)) * geo.size.width * 0.32,
                                y: CGFloat(sin(phase * 0.8 + Double(index))) * geo.size.height * 0.28
                            )
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
        .ignoresSafeArea()
    }
}

/// The Analytics sheet the top-right circle opens. Settings is one tap away from here, so
/// nothing about the account, the look or the sources is lost.
struct AnalyticsSheet: View {
    @Environment(\.presentationMode) private var presentation
    @State private var showingSettings = false

    var body: some View {
        NavigationView {
            StatsScreen()
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .foregroundColor(Theme.textSecondary)
                        }
                        .accessibilityLabel("Settings")
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { presentation.wrappedValue.dismiss() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showingSettings) {
            SettingsSheet()
        }
    }
}
