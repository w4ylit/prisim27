import SwiftUI

/// The recap as a story, the way Metrolist and BitChord show a wrapped: full screen, a row of progress
/// bars across the top, one slide at a time. Tap the right side to go on, the left to go back, hold to
/// pause. Each slide reveals its words in turn, the numbers count up, and the bars grow.
struct RecapStory: View {
    let recap: Recap
    let onClose: () -> Void

    @State private var index = 0
    @State private var progress: Double = 0
    @State private var paused = false
    @State private var accent: Color = Theme.accent

    /// How long a slide stays before the next one, without a tap.
    private let slideSeconds: Double = 6

    private var slides: [StorySlide] { StorySlide.slides(for: recap) }
    private var current: StorySlide { slides[min(index, slides.count - 1)] }

    var body: some View {
        ZStack {
            StoryBackdrop(accent: accent)

            slide(current)
                .id(index)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 26)
                .padding(.top, 96)
                .padding(.bottom, 40)

            tapZones

            VStack(spacing: 14) {
                progressBars
                header
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
        }
        .background(Color.black.ignoresSafeArea())
        .animation(Motion.gentle, value: index)
        .task(id: index) { await run() }
        .task {
            if let link = recap.artists.first?.artwork, let url = URL(string: link),
               let color = await PageAccent.color(for: url) {
                accent = color
            }
        }
    }

    // MARK: - Moving on

    /// One slide's clock: fills its bar, then moves to the next. Paused while the screen is held.
    private func run() async {
        progress = 0
        let step = 0.05 / slideSeconds
        while progress < 1 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if Task.isCancelled { return }
            if !paused { progress = min(1, progress + step) }
        }
        next()
    }

    private func next() {
        if index < slides.count - 1 {
            index += 1
        } else {
            onClose()
        }
    }

    private func previous() {
        if index > 0 {
            index -= 1
        } else {
            progress = 0
        }
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity)
                .onTapGesture { previous() }
            Color.clear
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity)
                .onTapGesture { next() }
        }
        .padding(.top, 90)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in paused = true }
                .onEnded { _ in paused = false }
        )
    }

    // MARK: - Chrome

    private var progressBars: some View {
        HStack(spacing: 4) {
            ForEach(slides.indices, id: \.self) { i in
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Color.white)
                                .frame(width: geo.size.width * fill(i))
                        }
                }
                .frame(height: 3)
            }
        }
    }

    private func fill(_ i: Int) -> CGFloat {
        if i < index { return 1 }
        if i == index { return CGFloat(progress) }
        return 0
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("YOUR RECAP")
                    .font(Theme.micro(10))
                    .letterSpacing(1.2)
                    .foregroundColor(.white)
                Text(rangeLabel)
                    .font(Theme.detail(12))
                    .foregroundColor(.white.opacity(0.7))
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.18)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close recap")
        }
    }

    private var rangeLabel: String {
        "\(StoryDate.short(recap.start)) to \(StoryDate.short(recap.end))"
    }

    // MARK: - Slides

    @ViewBuilder
    private func slide(_ kind: StorySlide) -> some View {
        switch kind {
        case .intro: introSlide
        case .minutes: minutesSlide
        case .topArtist: topArtistSlide
        case .songs: rankSlide(kicker: "YOUR TOP SONGS", title: "On repeat", entries: recap.songs)
        case .albums: rankSlide(kicker: "YOUR TOP ALBUMS", title: "Front to back", entries: recap.albums)
        case .artists: rankSlide(kicker: "YOUR TOP ARTISTS", title: "Your crew", entries: recap.artists)
        case .closing: closingSlide
        }
    }

    private var introSlide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            StoryRise(delay: 0) {
                Text("LISTENING SINCE")
                    .font(Theme.micro(11))
                    .letterSpacing(1.4)
                    .foregroundColor(.white.opacity(0.8))
            }
            StoryRise(delay: 0.2) {
                Text(StoryDate.long(recap.start))
                    .font(.system(size: 50, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StoryRise(delay: 0.6) {
                Text("Here is what you played.")
                    .font(Theme.body(18))
                    .foregroundColor(.white.opacity(0.85))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var minutesSlide: some View {
        let big = recap.minutes > 0 ? recap.minutes : recap.plays
        let unit = recap.minutes > 0 ? "minutes of music" : "plays"
        return VStack(alignment: .leading, spacing: 10) {
            Spacer()
            StoryRise(delay: 0) {
                Text("YOU LISTENED FOR")
                    .font(Theme.micro(11))
                    .letterSpacing(1.4)
                    .foregroundColor(.white.opacity(0.8))
            }
            StoryRise(delay: 0.1) {
                CountUp(target: big)
            }
            StoryRise(delay: 0.5) {
                Text(unit)
                    .font(Theme.title(24))
                    .foregroundColor(.white)
            }
            StoryRise(delay: 0.8) {
                Text(detailLine)
                    .font(Theme.body(15))
                    .foregroundColor(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var detailLine: String {
        var line = Fmt.count(recap.plays, "play")
        if let days = recap.activeDays {
            line += ", on \(Fmt.count(days, "day"))"
        }
        if recap.wholeMonth {
            line += ". Counted by the month YouTube Music keeps."
        }
        return line
    }

    private var topArtistSlide: some View {
        let top = recap.artists[0]
        return VStack(spacing: 20) {
            StoryRise(delay: 0) {
                Text("YOUR NUMBER ONE ARTIST")
                    .font(Theme.micro(11))
                    .letterSpacing(1.4)
                    .foregroundColor(.white.opacity(0.8))
            }
            StoryRise(delay: 0.15) {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    ArtistPhoto(entry: top, size: 230)
                        .scaleEffect(1 + 0.025 * sin(t * 1.6))
                }
            }
            StoryRise(delay: 0.4) {
                Text(top.name)
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
            }
            StoryRise(delay: 0.6) {
                Text(Fmt.count(top.plays, "play"))
                    .font(Theme.title(18))
                    .foregroundColor(.white.opacity(0.9))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func rankSlide(kicker: String, title: String, entries: [ListeningFacts.Entry]) -> some View {
        let most = max(entries.first?.plays ?? 1, 1)
        return VStack(alignment: .leading, spacing: 14) {
            StoryRise(delay: 0) {
                Text(kicker)
                    .font(Theme.micro(11))
                    .letterSpacing(1.4)
                    .foregroundColor(.white.opacity(0.8))
            }
            StoryRise(delay: 0.1) {
                Text(title)
                    .font(.system(size: 34, weight: .black, design: .rounded))
                    .foregroundColor(.white)
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                StoryRise(delay: 0.25 + Double(index) * 0.12) {
                    RankGrowRow(rank: index + 1, entry: entry, most: most, growDelay: 0.35 + Double(index) * 0.12)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var closingSlide: some View {
        let song = recap.songs.first
        return VStack(spacing: 18) {
            Spacer()
            StoryRise(delay: 0) {
                Text("THANKS FOR LISTENING")
                    .font(Theme.micro(11))
                    .letterSpacing(1.4)
                    .foregroundColor(.white.opacity(0.8))
            }
            if let song {
                StoryRise(delay: 0.2) {
                    StoryArt(url: song.artwork, size: 200)
                }
                StoryRise(delay: 0.45) {
                    VStack(spacing: 6) {
                        Text("Your top song was")
                            .font(Theme.body(15))
                            .foregroundColor(.white.opacity(0.85))
                        Text(song.name)
                            .font(.system(size: 28, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(song.subtitle)
                            .font(Theme.detail(13))
                            .foregroundColor(.white.opacity(0.75))
                    }
                }
            }
            StoryRise(delay: 0.8) {
                Text("See you in the next one.")
                    .font(Theme.title(16))
                    .foregroundColor(.white)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Slides

/// The order of the slides. Only the ones with something to show are made.
enum StorySlide: Equatable {
    case intro, minutes, topArtist, songs, albums, artists, closing

    static func slides(for recap: Recap) -> [StorySlide] {
        var list: [StorySlide] = [.intro, .minutes]
        if !recap.artists.isEmpty { list.append(.topArtist) }
        if !recap.songs.isEmpty { list.append(.songs) }
        if !recap.albums.isEmpty { list.append(.albums) }
        if recap.artists.count > 1 { list.append(.artists) }
        list.append(.closing)
        return list
    }
}

/// The colour behind every slide: the accent from the top artist's picture, drifting slowly so the
/// story is never still. It is never black.
private struct StoryBackdrop: View {
    let accent: Color

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Color.black
                LinearGradient(
                    colors: [accent.opacity(0.9), accent.opacity(0.35), Color.black],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Circle()
                    .fill(accent.opacity(0.7))
                    .frame(width: 320, height: 320)
                    .blur(radius: 70)
                    .offset(x: CGFloat(sin(t * 0.35)) * 90, y: CGFloat(cos(t * 0.27)) * 160 - 140)
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 260, height: 260)
                    .blur(radius: 80)
                    .offset(x: CGFloat(cos(t * 0.21)) * 120, y: CGFloat(sin(t * 0.31)) * 200 + 180)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Motion

/// Rises into place after a delay: the words of a slide arrive one after another.
private struct StoryRise<Content: View>: View {
    let delay: Double
    @ViewBuilder let content: () -> Content

    @State private var shown = false

    var body: some View {
        content()
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 26)
            .onAppear {
                withAnimation(.spring(response: 0.7, dampingFraction: 0.82).delay(delay)) {
                    shown = true
                }
            }
    }
}

/// A number that counts up to its value when the slide appears.
private struct CountUp: View {
    let target: Int

    @State private var shown = 0

    var body: some View {
        Text("\(shown)")
            .font(.system(size: 92, weight: .black, design: .rounded))
            .monospacedDigit()
            .foregroundColor(.white)
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .task {
                let steps = 40
                for step in 1...steps {
                    shown = Int(Double(target) * Double(step) / Double(steps))
                    try? await Task.sleep(nanoseconds: 30_000_000)
                    if Task.isCancelled { return }
                }
                shown = target
            }
    }
}

/// A rank row whose bar grows to its share of the first place.
private struct RankGrowRow: View {
    let rank: Int
    let entry: ListeningFacts.Entry
    let most: Int
    let growDelay: Double

    @State private var grown = false
    @State private var art: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.system(size: 15, weight: .black, design: .rounded))
                .foregroundColor(.white.opacity(0.8))
                .frame(width: 22, alignment: .leading)
            ArtworkView(image: art, size: 46, radius: 10)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name)
                    .font(Theme.title(15))
                    .foregroundColor(.white)
                    .lineLimit(1)
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: max(6, geo.size.width * CGFloat(entry.plays) / CGFloat(most)) * (grown ? 1 : 0))
                }
                .frame(height: 4)
                Text(Fmt.count(entry.plays, "play"))
                    .font(Theme.mono(10))
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .onAppear {
            withAnimation(Motion.gentle.delay(growDelay)) { grown = true }
        }
        .task {
            guard let link = entry.artwork, let url = URL(string: link),
                  let data = await PageArtwork.data(for: url) else { return }
            art = PageArtwork.image(data, maxSide: 160)
        }
    }
}

// MARK: - Pictures

/// The cover of a song or album, square, with its rounded corners.
private struct StoryArt: View {
    let url: String?
    let size: CGFloat

    @State private var image: UIImage?

    var body: some View {
        ArtworkView(image: image, size: size, radius: 22)
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            .task {
                guard let link = url, let address = URL(string: link),
                      let data = await PageArtwork.data(for: address) else { return }
                image = PageArtwork.image(data)
            }
    }
}

/// The artist's own photograph, read from the artist's page when the song names the artist's channel.
/// The cover is the fallback.
private struct ArtistPhoto: View {
    let entry: ListeningFacts.Entry
    let size: CGFloat

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.12))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.35, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 2))
        .task {
            if let channel = entry.artistID,
               let artist = try? await YTArtist.page(browseID: channel),
               let link = artist.artworkURL,
               let data = await PageArtwork.data(for: link) {
                image = PageArtwork.image(data)
                return
            }
            guard let link = entry.artwork, let address = URL(string: link),
                  let data = await PageArtwork.data(for: address) else { return }
            image = PageArtwork.image(data)
        }
    }
}

// MARK: - Dates

private enum StoryDate {
    static func short(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    static func long(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }
}
