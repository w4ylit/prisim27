import SwiftUI
import Perception

/// Metrolist's long-press menus, as iOS context menus.
///
/// Metrolist opens one menu for every kind of item and keeps the same order everywhere: playback
/// first, then the queue, then the account (like, dislike, playlists), then where the item leads
/// (its album, its artist), then sharing. Every row in the app uses one of the modifiers below, so
/// the same press offers the same things on every screen.

// MARK: - Songs on YouTube Music

/// A catalogue song: Play, Start radio, Play next, Add to queue, Like, Dislike, Add to playlist,
/// Go to album, Go to artist, Share.
struct RemoteSongMenu: ViewModifier {
    let track: RemoteTrack

    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @State private var choosingPlaylist = false
    @State private var sharing = false
    @State private var notice: String?

    private var placeholder: Track {
        StreamCache.shared.placeholder(for: track)
    }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                let rating = TrackRatings.shared.status(for: placeholder)
                Button {
                    play()
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                Button {
                    startRadio()
                } label: {
                    Label("Start radio", systemImage: "dot.radiowaves.left.and.right")
                }
                Divider()
                Button {
                    player.playNextOrStart(remote: track)
                } label: {
                    Label("Play next", systemImage: "arrow.turn.down.right")
                }
                Button {
                    player.addToQueueOrStart(remote: track)
                } label: {
                    Label("Add to queue", systemImage: "text.badge.plus")
                }
                Divider()
                Button {
                    TrackRatings.shared.rate(.like, for: placeholder)
                } label: {
                    Label(rating == .like ? "Unlike" : "Like",
                          systemImage: rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                Button {
                    TrackRatings.shared.rate(.dislike, for: placeholder)
                } label: {
                    Label(rating == .dislike ? "Remove dislike" : "Dislike",
                          systemImage: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                }
                Button {
                    choosingPlaylist = true
                } label: {
                    Label("Add to playlist", systemImage: "music.note.list")
                }
                Divider()
                if let albumID = track.albumID, !albumID.isEmpty {
                    Button {
                        app.openFromPlayer(PageRequest(title: track.album, browseID: albumID))
                    } label: {
                        Label("Go to album", systemImage: "square.stack")
                    }
                }
                if !artistName.isEmpty {
                    Button {
                        app.openFromPlayer(PageRequest(title: artistName, lookup: .artist(artistName)))
                    } label: {
                        Label("Go to artist", systemImage: "person.crop.circle")
                    }
                }
                Divider()
                Button {
                    sharing = true
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            .sheet(isPresented: $choosingPlaylist) {
                AddToPlaylistSheet(videoID: track.id, title: track.title)
            }
            .sheet(isPresented: $sharing) {
                ShareSheet(items: [YouTubeLinks.watch(track.id)])
            }
            .alert(isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Alert(
                    title: Text("YouTube Music"),
                    message: Text(notice ?? ""),
                    dismissButton: .default(Text("OK"))
                )
            }
    }

    private var artistName: String {
        ArtistCredits.primary(in: track.artist)
    }

    /// Plays the song as a tap does, without opening the player.
    private func play() {
        let song = track
        let player = player
        player.prepare(StreamCache.shared.placeholder(for: song))
        Task {
            await RemoteAutoplay.shared.begin(song, player: player)
        }
    }

    /// The song first, then the radio YouTube Music builds from it, as one queue.
    private func startRadio() {
        let seed = track
        let player = player
        Task {
            let radio = (try? await InnerTube.nextUp(videoID: seed.id)) ?? []
            await RemoteAutoplay.shared.play([seed] + radio, startingAt: 0, player: player)
        }
    }
}

// MARK: - Albums, playlists and artists

/// An album, playlist or artist from YouTube Music: Play, Shuffle, Play next, Add to queue (or
/// Subscribe, for an artist), Share.
struct CollectionMenu: ViewModifier {
    let browseID: String
    let title: String

    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @State private var sharing = false
    @State private var notice: String?

    private var isArtist: Bool {
        RemoteLink.isArtist(browseID)
    }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button {
                    playAll(shuffled: false)
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                Button {
                    playAll(shuffled: true)
                } label: {
                    Label("Shuffle", systemImage: "shuffle")
                }
                Divider()
                if isArtist {
                    let subscribed = SubscribedChannels.contains(browseID)
                    Button {
                        toggleSubscription(!subscribed)
                    } label: {
                        Label(subscribed ? "Unsubscribe" : "Subscribe",
                              systemImage: subscribed ? "bell.slash" : "bell.badge")
                    }
                } else {
                    Button {
                        queue(next: true)
                    } label: {
                        Label("Play next", systemImage: "arrow.turn.down.right")
                    }
                    Button {
                        queue(next: false)
                    } label: {
                        Label("Add to queue", systemImage: "text.badge.plus")
                    }
                }
                Divider()
                Button {
                    sharing = true
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            .sheet(isPresented: $sharing) {
                ShareSheet(items: [YouTubeLinks.page(browseID)])
            }
            .alert(isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Alert(
                    title: Text("YouTube Music"),
                    message: Text(notice ?? ""),
                    dismissButton: .default(Text("OK"))
                )
            }
    }

    /// The songs a page plays: an artist's top songs, or an album's or playlist's tracks.
    private func loadTracks() async -> [RemoteTrack] {
        if isArtist {
            return (try? await YTArtist.page(browseID: browseID))?.topSongs ?? []
        }
        return (try? await YTMusicHome.collection(browseID: browseID))?.tracks ?? []
    }

    private func playAll(shuffled: Bool) {
        let player = player
        Task {
            var tracks = await loadTracks()
            guard !tracks.isEmpty else {
                await MainActor.run { notice = "Could not load \(title)." }
                return
            }
            if shuffled { tracks.shuffle() }
            await RemoteAutoplay.shared.play(tracks, startingAt: 0, player: player)
        }
    }

    private func queue(next: Bool) {
        let player = player
        Task {
            let tracks = await loadTracks()
            guard !tracks.isEmpty else {
                await MainActor.run { notice = "Could not load \(title)." }
                return
            }
            if player.current == nil || player.queue.isEmpty {
                await RemoteAutoplay.shared.play(tracks, startingAt: 0, player: player)
            } else if next {
                // Each song goes straight after the one before it, so the order reads correctly.
                for track in tracks.reversed() {
                    player.playNext(RemoteAutoplay.shared.register(track))
                }
            } else {
                player.enqueue(tracks.map { RemoteAutoplay.shared.register($0) })
            }
        }
    }

    private func toggleSubscription(_ wanted: Bool) {
        Task {
            let failure = await Subscriptions.set(wanted, channelID: browseID)
            await MainActor.run {
                if let failure {
                    notice = failure
                } else {
                    SubscribedChannels.remember(browseID, subscribed: wanted)
                }
            }
        }
    }
}

// MARK: - Songs on this phone

/// The menu items for a song on this phone: Play next, Add to queue, Like, Dislike, and Song info
/// when the screen has one to show.
struct TrackMenuItems: View {
    let track: Track
    var onInfo: (() -> Void)? = nil

    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            let rating = TrackRatings.shared.status(for: track)
            Button {
                player.playNextOrStart(track)
            } label: {
                Label("Play next", systemImage: "arrow.turn.down.right")
            }
            Button {
                player.addToQueueOrStart(track)
            } label: {
                Label("Add to queue", systemImage: "text.badge.plus")
            }
            Divider()
            Button {
                TrackRatings.shared.rate(.like, for: track)
            } label: {
                Label(rating == .like ? "Unlike" : "Like",
                      systemImage: rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
            }
            Button {
                TrackRatings.shared.rate(.dislike, for: track)
            } label: {
                Label(rating == .dislike ? "Remove dislike" : "Dislike",
                      systemImage: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            if let onInfo {
                Divider()
                Button {
                    onInfo()
                } label: {
                    Label("Song info", systemImage: "info.circle")
                }
            }
    
        }
    }
}

// MARK: - Add to playlist

/// The account's own playlists, to choose one for the song.
struct AddToPlaylistSheet: View {
    let videoID: String
    let title: String

    @Environment(\.presentationMode) private var presentation
    @State private var playlists: [AccountCollection] = []
    @State private var loading = true
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ZStack {
                    Theme.background.ignoresSafeArea()
                    ScrollView(showsIndicators: false) {
                        ListStack(alignment: .leading, spacing: 0) {
                            if loading {
                                ProgressView()
                                    .padding(.vertical, 24)
                                    .frame(maxWidth: .infinity)
                            }
                            ForEach(playlists) { playlist in
                                Button {
                                    add(to: playlist)
                                } label: {
                                    Text(playlist.title)
                                        .font(Theme.detail(15))
                                        .foregroundColor(Theme.textPrimary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 12)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(PressShrinkStyle())
                                .disabled(busy)
                                Divider().background(Theme.edge)
                            }
                            if !loading, playlists.isEmpty {
                                Text(message ?? "No playlists on this account yet.")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.textSecondary)
                                    .padding(.vertical, 16)
                            } else if let message {
                                Text(message)
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.textSecondary)
                                    .padding(.vertical, 12)
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 8)
                    }
                }
                .navigationTitle("Add to playlist")
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { presentation.wrappedValue.dismiss() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }
            }
            .navigationViewStyle(.stack)
            .task { await reload() }
    
        }
    }

    private func reload() async {
        guard await YouTubeWrite.hasAccount() else {
            await MainActor.run {
                message = "Sign in from Settings first. Playlists belong to your account."
                loading = false
            }
            return
        }
        do {
            let found = try await YouTubeAccount.collections(.playlists)
            await MainActor.run {
                // The liked-songs list is not a playlist that can take a song.
                playlists = found.filter { $0.id != "VLLM" }
                loading = false
            }
        } catch {
            await MainActor.run {
                message = error.localizedDescription
                loading = false
            }
        }
    }

    private func add(to playlist: AccountCollection) {
        busy = true
        message = nil
        Task {
            let failure = await YouTubeWrite.addVideo(videoID, toPlaylist: playlist.id)
            await MainActor.run {
                busy = false
                if let failure {
                    message = failure
                } else {
                    presentation.wrappedValue.dismiss()
                }
            }
        }
    }
}

// MARK: - Modifiers

extension View {
    /// Long press a YouTube Music song.
    func remoteSongMenu(_ track: RemoteTrack) -> some View {
        modifier(RemoteSongMenu(track: track))
    }

    /// Long press an album, playlist or artist from YouTube Music.
    func collectionMenu(browseID: String, title: String) -> some View {
        modifier(CollectionMenu(browseID: browseID, title: title))
    }

    /// Long press a card from a shelf: a song plays from it, anything else opens a page, so the
    /// menu is the one that matches what the card is.
    @ViewBuilder
    func homeItemMenu(_ item: HomeItem) -> some View {
        if let remote = item.remote {
            self.remoteSongMenu(remote)
        } else if let browseID = item.browseID {
            self.collectionMenu(browseID: browseID, title: item.title)
        } else {
            self
        }
    }
}
