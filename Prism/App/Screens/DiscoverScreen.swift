import SwiftUI

/// The Discover tab's switch, in Settings > Appearance. On by default.
enum DiscoverSettings {
    static let key = "prism.discoverTab.v1"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}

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
    @EnvironmentObject private var player: LocalPlayer
    @StateObject private var cache = StreamCache.shared
    @ObservedObject private var ports = PortSwitches.shared

    @State private var sections: [DiscoverSection] = []
    @State private var phase: Phase = .idle

    private enum Phase: Equatable {
        case idle, loading, loaded, empty, failed
    }

    var body: some View {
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(section.items) { item in
                            card(item)
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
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

    private func tile(_ item: RemoteSearchItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteArtwork(url: item.artworkURL, size: 140, radius: 10)
            Text(item.title)
                .font(Theme.body(13))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(2)
            Text(item.subtitle)
                .font(Theme.body(11))
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
        }
        .frame(width: 140, alignment: .leading)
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
