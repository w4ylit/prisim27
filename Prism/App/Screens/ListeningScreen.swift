import SwiftUI

/// The Listening page, opened from Settings. Chips across the top: Recap is the whole picture; Songs,
/// Albums and Artists each show one card of fun facts, then their top five with their covers.
struct ListeningScreen: View {
    @ObservedObject private var log = PlayLog.shared
    @State private var chip: ListeningChip = .recap

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                chipBar

                if chip == .recap {
                    StatsScreen(embedded: true)
                } else {
                    // Keyed by the chip, so a card is drawn for each chip and not carried over.
                    ChipPage(chip: chip, events: log.events)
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
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ListeningChip.allCases) { option in
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { chip = option }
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
}

/// One chip's page: its fact card, then the top five.
private struct ChipPage: View {
    let chip: ListeningChip
    let events: [PlayEvent]

    @State private var fact: ListeningFact?
    @State private var photo: UIImage?
    @State private var backdrop: UIImage?
    @State private var loaded = false

    private var top: [ListeningFacts.Entry] { ListeningFacts.top(chip, events: events) }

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
        .task { await load() }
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
                .tracking(0.9)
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
        let made = await ListeningFacts.fact(for: chip, events: events)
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
                    .tracking(1.2)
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
                    .tracking(1.2)
                    .foregroundColor(.white.opacity(0.8))
                Text(fact.detail)
                    .font(Theme.title(22))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Tap to turn back")
                    .font(Theme.micro(9))
                    .tracking(0.8)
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
