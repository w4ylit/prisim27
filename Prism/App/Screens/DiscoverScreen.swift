import SwiftUI
import Perception

/// One shelf of the Explore page. Cards open a page or play a song; rows are a plain list.
struct DiscoverSection: Identifiable {
    let id: String
    let title: String
    let isCards: Bool
    let items: [RemoteSearchItem]
}

/// YouTube Music's Explore page: new releases, charts and genre shelves. Songs play on tap, and
/// albums, artists and playlists open their page. Ported from Trop's Explore (GPL-3.0). It reads
/// through the SwiftyTube port, so it needs the SwiftyTube switch in the Workbench.
struct DiscoverScreen: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @StateObject private var cache = StreamCache.shared
    @ObservedObject private var ports = PortSwitches.shared

    @State private var sections: [DiscoverSection] = []
    @State private var phase: Phase = .idle

    private enum Phase: Equatable {
        case idle, loading, loaded, empty, failed
    }

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        Text("Discover")
                            .font(Theme.display(30))
                            .foregroundColor(Theme.textPrimary)
                        content
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 8)
                }
                .refreshable { await reload() }
                .bottomContentInset()
                .background(Theme.background.ignoresSafeArea())
                .navigationBarHidden(true)
            }
            .onAppear(perform: load)
            .onChange(of: ports.swiftyTube) { on in
                if on {
                    phase = .idle
                    load()
                }
            }
            // Signing in or out changes the personal shelves, so the page is read again.
            .onReceive(YouTubeSession.shared.$generation.dropFirst()) { _ in
                guard ports.swiftyTube else { return }
                phase = .idle
                load()
            }
    
        }
    }

    @ViewBuilder
    private var content: some View {
        if !ports.swiftyTube {
            message("Discover needs SwiftyTube. Turn it on in Settings > Workbench.")
        } else if phase == .idle || phase == .loading {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .padding(.top, 40)
        } else if phase == .failed {
            message("Discover did not load. Pull down to try again.")
        } else if phase == .empty {
            message("Nothing to show here yet.")
        } else {
            ForEach(sections) { section in
                sectionView(section)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(13))
            .foregroundColor(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 24)
    }

    private func sectionView(_ section: DiscoverSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(section.title)
                .font(Theme.title(17))
                .foregroundColor(Theme.textPrimary)
            if section.isCards {
                // BitChord's Explore look: two to a row, each tile in its own colour with the
                // cover tilted at the corner. Lazy, since a shelf can run long.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                    ForEach(section.items) { item in
                        card(item)
                    }
                }
            } else {
                ListStack(spacing: 0) {
                    ForEach(section.items) { item in
                        row(item)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel(radius: Theme.corner)
            }
        }
    }

    @ViewBuilder
    private func card(_ item: RemoteSearchItem) -> some View {
        if let track = item.track {
            Button(action: { play(track) }) {
                tile(item)
            }
            .buttonStyle(.plain)
        } else if let browseID = item.browseID {
            NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                tile(item)
            }
            .buttonStyle(.plain)
        }
    }

    /// One tile: the colour comes from the title, so a shelf keeps its colours from one visit to the
    /// next. The name sits top-left; the cover is tilted past the bottom-right corner.
    private func tile(_ item: RemoteSearchItem) -> some View {
        let color = MoodColor.color(for: item.title)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [color, color.darkened(0.68)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Color.white.opacity(0.22)
                .frame(width: 82, height: 82)
                .overlay {
                    RemoteArtwork(url: item.artworkURL, size: 82, radius: 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .rotationEffect(.degrees(16))
                .offset(x: 10, y: 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(12)
            Text(item.title)
                .font(Theme.title(14).weight(.bold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.trailing, 48)
                .padding(12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 100)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityLabel(item.title)
    }

    @ViewBuilder
    private func row(_ item: RemoteSearchItem) -> some View {
        if let track = item.track {
            Button(action: { play(track) }) {
                RemoteTrackRow(track: track, isBusy: cache.isBusy(track.id))
            }
            .buttonStyle(.plain)
        } else if let browseID = item.browseID {
            NavigationLink(destination: RemoteDestination(title: item.title, browseID: browseID)) {
                HStack(spacing: 12) {
                    RemoteArtwork(url: item.artworkURL, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(Theme.body(14))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Text(item.subtitle)
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
    }

    /// The same path as Search: the player opens on the tap and the audio resolves behind it.
    private func play(_ remote: RemoteTrack) {
        player.prepare(cache.placeholder(for: remote))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.begin(remote, player: player) }
    }

    private func load() {
        guard ports.swiftyTube, phase == .idle else { return }
        Task { await reload() }
    }

    private func reload() async {
        guard ports.swiftyTube else {
            phase = .idle
            return
        }
        phase = .loading
        // Signed in, YouTube Music's own front page is personal: its shelves come first, then the
        // Explore page, which is the same for everyone. Signed out, only Explore is shown.
        var personal: [DiscoverSection] = []
        if ListeningHistory.signedIn, let shelves = try? await YTMusicHome.feed() {
            personal = TubeBridge.discoverSections(from: shelves)
        }
        do {
            let explore = try await TubeBridge.discoverSections()
            sections = personal + explore
            phase = sections.isEmpty ? .empty : .loaded
        } catch {
            sections = personal
            phase = personal.isEmpty ? .failed : .loaded
        }
    }
}

/// BitChord's `MoodColor`: one of eight colours, picked by the title's Java `hashCode`, so a shelf
/// keeps the colour it has on Android.
enum MoodColor {
    static let palette: [UInt32] = [0xE64A19, 0xEC0B65, 0x8664AC, 0x6B4EFF, 0xBE6100, 0x233C78, 0x4D97E5, 0xAA267E]

    static func index(for title: String) -> Int {
        Int((javaHashCode(title) & Int32.max) % 8)
    }

    static func color(for title: String) -> Color {
        let rgb = palette[index(for: title)]
        return Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    /// `String.hashCode()`: s[0]·31^(n-1) + … + s[n-1] over UTF-16 units, wrapping at 32 bits.
    static func javaHashCode(_ text: String) -> Int32 {
        text.utf16.reduce(Int32(0)) { hash, unit in hash &* 31 &+ Int32(unit) }
    }
}

private extension Color {
    /// The colour with each channel scaled by `factor` (the tile gradient's darker end).
    func darkened(_ factor: Double) -> Color {
        let ui = UIColor(self)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return Color(red: red * factor, green: green * factor, blue: blue * factor, opacity: alpha)
    }
}
