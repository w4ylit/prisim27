import SwiftUI

/// The Listening page, opened from Settings. Chips across the top: Recap is the whole picture, with a
/// recap story made from any day you choose; Songs, Albums and Artists each show one card of fun facts,
/// then their top five with their covers.
struct ListeningScreen: View {
    @ObservedObject private var log = PlayLog.shared
    @ObservedObject private var history = ListeningHistory.shared
    @State private var chip: ListeningChip = .recap
    /// The history has been asked for at least once, so a page that waits on it can start.
    @State private var attempted = false

    @State private var pickerOpen = false
    @State private var building = false
    /// How far the build is, when the history is not what is being read.
    @State private var buildFraction: Double = 0
    @State private var buildTask: Task<Void, Never>?
    @State private var story: Recap?
    @State private var noRecap = false

    /// The phone's own log, as plays. Only it knows the day of each play. Derived when the log changes,
    /// not on every render.
    @State private var dated: [ListeningPlay] = []
    /// What the chips rank: the YouTube Music history when it is there, else the phone's own log.
    @State private var plays: [ListeningPlay] = []
    /// Signed out, the chips can start at once. Signed in, they wait for the history to be asked for.
    private var ready: Bool { !ListeningHistory.signedIn || attempted }
    private var earliest: Date? { history.earliest }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                chipBar

                if chip == .recap {
                    StatsScreen(embedded: true)
                    recapCard
                } else {
                    // Keyed by the chip, so a card is drawn for each chip and not carried over.
                    ChipPage(chip: chip, plays: plays, dated: dated, ready: ready)
                        .id(chip)
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 6)
        }
        .bottomContentInset(breath: 20)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Listening")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            derivePlays(from: log.events)
            await history.refresh()
            attempted = true
            derivePlays(from: log.events)
        }
        .onReceive(log.$events) { events in derivePlays(from: events) }
        .onChange(of: history.periods.count) { _ in derivePlays(from: log.events) }
        .overlay {
            if building { loadingLayer }
        }
        .sheet(isPresented: $pickerOpen) {
            RecapPicker(earliest: earliest ?? Date(), onMake: { start, end in
                pickerOpen = false
                makeRecap(from: start, through: end)
            })
        }
        .fullScreenCover(item: $story) { recap in
            RecapStory(recap: recap, onClose: { story = nil })
        }
        .alert("No recap", isPresented: $noRecap) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("There is nothing to recap from that day.")
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ListeningChip.allCases) { option in
                    Button {
                        withAnimation(Motion.quick) { chip = option }
                    } label: {
                        Text(option.title)
                            .font(Theme.detail(13))
                            .foregroundColor(chip == option ? Theme.background : Theme.textPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(chip == option ? Theme.textPrimary : Theme.panel)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chip == option ? .isSelected : [])
                }
            }
        }
    }

    // MARK: - The recap

    private var recapCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MAKE A RECAP")
                .font(Theme.micro(9))
                .letterSpacing(0.9)
                .foregroundColor(Theme.textSecondary)
            Text("Your story, from a day you choose")
                .font(Theme.title(18))
                .foregroundColor(Theme.textPrimary)
            Text(recapNote)
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: openPicker) {
                Text(history.isReading ? "Reading your history…" : "Choose a start day")
                    .font(Theme.detail(14))
                    .foregroundColor(Theme.background)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.textPrimary))
            }
            .buttonStyle(.plain)
            .disabled(earliest == nil || history.isReading || building)
            .opacity(earliest == nil ? 0.5 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(Theme.panel)
        )
    }

    private var recapNote: String {
        if earliest == nil {
            return "Play something first. The recap starts from your first listen."
        }
        if ListeningHistory.signedIn {
            return "Built from your YouTube Music history. YouTube keeps older listening by month, so an earlier start day counts its whole month."
        }
        return "Built from the plays on this phone."
    }

    private func derivePlays(from events: [PlayEvent]) {
        dated = events.map { ListeningPlay(event: $0) }
        plays = ListeningHistory.signedIn && !history.periods.isEmpty ? history.allPlays : dated
    }

    private func openPicker() {
        Task {
            await history.refresh()
            pickerOpen = true
        }
    }

    /// Reads the history, builds the recap from the chosen day to today, then shows it as a story. The
    /// page dims while it works, and can be cancelled.
    /// `through` is the last day counted; nil counts until today.
    private func makeRecap(from start: Date, through last: Date?) {
        buildTask?.cancel()
        buildFraction = 0.02
        building = true
        buildTask = Task {
            await history.refresh()
            if Task.isCancelled { return }
            buildFraction = 0.95
            let calendar = Calendar.current
            let now = Date()
            // The end is exclusive: the day after the last day picked, or now when counting until today.
            let upper = last.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) } ?? now
            let (picked, wholeMonth) = history.plays(from: start, to: upper)
            let made = RecapBuilder.make(start: start, end: last ?? now, plays: picked, wholeMonth: wholeMonth)
            buildFraction = 1
            try? await Task.sleep(nanoseconds: 400_000_000)
            if Task.isCancelled { return }
            building = false
            if let made {
                story = made
            } else {
                noRecap = true
            }
        }
    }

    private func cancelBuild() {
        buildTask?.cancel()
        buildTask = nil
        building = false
    }

    /// The dimmed page with the build's bar, a blinking title and percentage, and a cancel beneath.
    /// Nothing blinks down to black: the lowest opacity is half.
    private var loadingLayer: some View {
        let shown = history.isReading ? 0.02 + history.progress * 0.9 : buildFraction
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 22) {
                TimelineView(.animation) { context in
                    let pulse = (sin(context.date.timeIntervalSinceReferenceDate * 3.2) + 1) / 2
                    VStack(spacing: 14) {
                        Text("Building your recap")
                            .font(Theme.title(20))
                            .foregroundColor(.white.opacity(0.5 + 0.5 * pulse))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.16))
                            Capsule()
                                .fill(Theme.accent.opacity(0.55 + 0.45 * pulse))
                                .frame(width: 260 * CGFloat(shown))
                        }
                        .frame(width: 260, height: 8)
                        Text("\(Int(shown * 100))%")
                            .font(Theme.mono(12))
                            .foregroundColor(.white.opacity(0.6 + 0.4 * pulse))
                    }
                }
                Button(action: cancelBuild) {
                    Text("Cancel")
                        .font(Theme.detail(14))
                        .foregroundColor(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(Theme.panelLift))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The days the recap covers: a start day, limited to the first listen on the YouTube Music history, and
/// an end day that is optional. Left off, the recap counts until today.
struct RecapPicker: View {
    let earliest: Date
    let onMake: (Date, Date?) -> Void

    @State private var start: Date
    @State private var endsOn = false
    @State private var end: Date

    init(earliest: Date, onMake: @escaping (Date, Date?) -> Void) {
        self.earliest = earliest
        self.onMake = onMake
        // A year back, or the first listen if that is later.
        let year = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? earliest
        let first = max(earliest, year)
        _start = State(initialValue: first)
        _end = State(initialValue: Date())
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Your recap runs from")
                        .font(Theme.title(20))
                        .foregroundColor(Theme.textPrimary)
                    Text("The first listen on your YouTube Music history was \(RecapPicker.format(earliest)). YouTube dates older listening by month, so the start counts from the first day of that period.")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    DatePicker("Start day", selection: $start, in: earliest...Date(), displayedComponents: .date)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .onChange(of: start) { newStart in
                            if end < newStart { end = newStart }
                        }

                    Toggle(isOn: $endsOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Pick an end day")
                                .font(Theme.title(15))
                                .foregroundColor(Theme.textPrimary)
                            Text(endsOn ? "Counts up to \(RecapPicker.format(end))." : "Off: counts until today.")
                                .font(Theme.micro(10))
                                .foregroundColor(Theme.textTertiary)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                    if endsOn {
                        DatePicker("End day", selection: $end, in: start...Date(), displayedComponents: .date)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                    }

                    Button {
                        onMake(start, endsOn ? end : nil)
                    } label: {
                        Text("Make recap")
                            .font(Theme.detail(15))
                            .foregroundColor(Theme.background)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Capsule().fill(Theme.textPrimary))
                    }
                    .buttonStyle(.plain)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Recap")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
    }

    private static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

/// One chip's page: its fact card, then the top five. Waits until `ready`, so the card is made from
/// the history and not from an empty list.
private struct ChipPage: View {
    let chip: ListeningChip
    let plays: [ListeningPlay]
    let dated: [ListeningPlay]
    let ready: Bool

    @State private var fact: ListeningFact?
    @State private var photo: UIImage?
    @State private var backdrop: UIImage?
    @State private var loaded = false

    /// The ranking, made when the page loads and when the plays change.
    @State private var top: [ListeningFacts.Entry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let fact {
                FactFlipCard(fact: fact, photo: photo, backdrop: backdrop)
            } else if loaded {
                emptyCard
            } else {
                Theme.panel
                    .frame(maxWidth: .infinity)
                    .aspectRatio(0.78, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }

            if !top.isEmpty {
                topList
            }
        }
        .task(id: ready) {
            top = ListeningFacts.top(chip, plays: plays)
            guard ready else { return }
            await load()
            // Artists get their own photographs once the list is shown.
            if chip == .artists {
                top = await ListeningFacts.withArtistPhotos(top)
            }
        }
        .onChange(of: plays.count) { _ in top = ListeningFacts.top(chip, plays: plays) }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
            Text("Nothing to show yet")
                .font(Theme.title(16))
                .foregroundColor(Theme.textPrimary)
            Text("Play something and a card appears here. It stays the same for a day, then a new one is drawn.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Theme.panel)
        )
    }

    private var topList: some View {
        let most = max(top.first?.plays ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("TOP \(chip.title.uppercased())")
                .font(Theme.micro(9))
                .letterSpacing(0.9)
                .foregroundColor(Theme.textSecondary)
            ForEach(Array(top.enumerated()), id: \.element.id) { index, entry in
                TopRow(rank: index + 1, entry: entry, most: most)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).fill(Theme.panel)
        )
    }

    /// The card for this chip, then its picture, blurred for the back. The card is drawn first, so a
    /// slow picture never holds the text back.
    private func load() async {
        let made = await ListeningFacts.fact(for: chip, plays: plays, dated: dated)
        fact = made
        loaded = true
        guard let made, let link = made.imageURL, let url = URL(string: link) else { return }
        guard let data = await PageArtwork.data(for: url) else { return }
        photo = PageArtwork.image(data)
        let key = link
        backdrop = await Task.detached(priority: .userInitiated) {
            BlurredArt.image(for: data, key: key, radius: 24)
        }.value
    }
}

/// The big card: the picture and the headline on the front; the blurred picture and the detail on the
/// back. Tap to turn it over. Styled after the Replay cards in BitChord: one large number or line over
/// the artwork, with a small label above it.
struct FactFlipCard: View {
    let fact: ListeningFact
    let photo: UIImage?
    let backdrop: UIImage?

    @State private var flipped = false

    private let corner: CGFloat = 28

    var body: some View {
        ZStack {
            front
                .opacity(flipped ? 0 : 1)
            back
                .opacity(flipped ? 1 : 0)
                .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(0.78, contentMode: .fit)
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onTapGesture {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.82)) { flipped.toggle() }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Turns the card over")
    }

    private var front: some View {
        ZStack(alignment: .bottomLeading) {
            cover(photo)
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.85)],
                startPoint: .center,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 10) {
                Text(fact.kicker)
                    .font(Theme.micro(10))
                    .letterSpacing(1.2)
                    .foregroundColor(.white.opacity(0.8))
                Text(fact.headline)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
            }
            .padding(22)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private var back: some View {
        ZStack {
            cover(backdrop)
            Color.black.opacity(0.42)
            VStack(alignment: .leading, spacing: 14) {
                Text(fact.kicker)
                    .font(Theme.micro(10))
                    .letterSpacing(1.2)
                    .foregroundColor(.white.opacity(0.8))
                Text(fact.detail)
                    .font(Theme.title(22))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Tap to turn back")
                    .font(Theme.micro(9))
                    .letterSpacing(0.8)
                    .foregroundColor(.white.opacity(0.6))
            }
            .padding(22)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    /// A picture that fills the card and never changes the card's size. Without a picture, a plain panel.
    @ViewBuilder
    private func cover(_ image: UIImage?) -> some View {
        Theme.panelLift
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 48, weight: .semibold))
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .clipped()
    }
}

/// One of the top five: rank, cover, name, and a bar sized against the first place.
private struct TopRow: View {
    let rank: Int
    let entry: ListeningFacts.Entry
    let most: Int

    @State private var art: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Theme.textSecondary)
                .frame(width: 16, alignment: .leading)
            ArtworkView(image: art, size: 44, radius: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name)
                    .font(Theme.body(14))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.textPrimary.opacity(0.7))
                        .frame(width: max(6, geo.size.width * CGFloat(entry.plays) / CGFloat(most)))
                }
                .frame(height: 3)
                if !entry.subtitle.isEmpty {
                    Text(entry.subtitle)
                        .font(Theme.micro(9))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(Fmt.count(entry.plays, "play"))
                .font(Theme.mono(9))
                .foregroundColor(Theme.textSecondary)
        }
        .task {
            guard let link = entry.artwork, let url = URL(string: link),
                  let data = await PageArtwork.data(for: url) else { return }
            art = PageArtwork.image(data, maxSide: 160)
        }
    }
}
