import SwiftUI
import Perception

/// The signed-in account, drawn as what it is: five pages of the same library the
/// listener built in YouTube Music.
///
/// Nothing here is cached to disk and nothing is copied — these are names that
/// resolve when played, exactly like a Home card. The tabs are chips rather than
/// segments because five of them do not fit on a 320-point screen.
struct AccountScreen: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var session: YouTubeSession

    @State private var page: YouTubeAccount.Page = .songs
    @State private var tracks: [RemoteTrack] = []
    @State private var collections: [AccountCollection] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var loaded: Set<String> = []

    private var signedIn: Bool { session.isSignedIn || YouTubeAuth.isSignedIn }

    var body: some View {
        WithPerceptionTracking {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if signedIn {
                        Text("Your YouTube Music library")
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textSecondary)
                        chips
                        content
                    } else {
                        EmptyNote(
                            icon: "person.crop.circle.badge.questionmark",
                            title: "Not signed in",
                            message: "Sign in from Settings to see your liked songs, albums and playlists here."
                        )
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: loadIfNeeded)
    
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(YouTubeAccount.Page.allCases) { entry in
                    let selected = entry == page
                    Button(action: {
                        guard page != entry else { return }
                        page = entry
                        tracks = []
                        collections = []
                        error = nil
                        loadIfNeeded()
                    }) {
                        Text(entry.title)
                            .font(Theme.micro(10))
                            .letterSpacing(0.6)
                            .foregroundColor(selected ? Theme.background : Theme.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(selected ? Theme.textPrimary : Theme.panel)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading, tracks.isEmpty, collections.isEmpty {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Loading…")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(.vertical, 8)
        } else if let error, tracks.isEmpty, collections.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(error)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { load(force: true) }
                    .font(Theme.detail(12))
                    .foregroundColor(Theme.accent)
            }
            .padding(.vertical, 8)
        } else if page.isTracks {
            trackList
        } else {
            collectionGrid
        }
    }

    @ViewBuilder
    private var trackList: some View {
        if tracks.isEmpty {
            Text(page == .history ? "Nothing played yet." : "Nothing liked yet.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .padding(.vertical, 8)
        } else {
            PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                play(from: 0)
            }
            ListStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    Button {
                        play(from: index)
                    } label: {
                        HStack(spacing: 10) {
                            RemoteArtwork(url: track.artworkURL, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(Theme.micro(10))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if track.duration > 0 {
                                Text(Fmt.time(track.duration))
                                    .font(Theme.mono(9))
                                    .foregroundColor(Theme.textTertiary)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .remoteSongMenu(track)
                    Divider().background(Theme.edge).padding(.leading, 50)
                }
            }
        }
    }

    @ViewBuilder
    private var collectionGrid: some View {
        if collections.isEmpty {
            Text("Nothing here yet.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .padding(.vertical, 8)
        } else {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 14
            ) {
                ForEach(collections) { item in
                    NavigationLink(destination: CollectionScreen(title: item.title, browseID: item.id)) {
                        VStack(alignment: .leading, spacing: 5) {
                            RemoteArtwork(url: item.artworkURL, size: 140)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text(item.title)
                                .font(Theme.title(13))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Loading

    private func loadIfNeeded() {
        guard signedIn else { return }
        if loaded.contains(page.rawValue) { return }
        load(force: false)
    }

    private func load(force: Bool) {
        if force { AccountStore.shared.clear() }
        isLoading = true
        error = nil
        let requested = page

        Task {
            do {
                if requested.isTracks {
                    let found = try await YouTubeAccount.tracks(requested)
                    guard requested == page else { return }
                    tracks = found
                    collections = []
                    if found.isEmpty {
                        error = "Your account returned nothing for \(requested.title.lowercased())."
                    }
                } else {
                    let found = try await YouTubeAccount.collections(requested)
                    guard requested == page else { return }
                    collections = found
                    tracks = []
                    if found.isEmpty {
                        error = "Your account returned nothing for \(requested.title.lowercased())."
                    }
                }
                loaded.insert(requested.rawValue)
                Trace.mark("account.\(requested.rawValue) \(requested.isTracks ? tracks.count : collections.count)")
            } catch {
                self.error = error.localizedDescription
                Trace.mark("account.\(requested.rawValue) failed: \(error.localizedDescription.prefix(40))")
            }
            isLoading = false
        }
    }

    private func play(from index: Int) {
        guard tracks.indices.contains(index) else { return }
        let all = tracks
        player.prepare(StreamCache.shared.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }
}
