import SwiftUI
import UIKit

/// An artist's page, built the way the reference builds one.
///
/// The photograph fills the top and the name sits on the last of it; the name moves with the
/// photograph rather than drifting, and when it is nearly gone a translucent bar takes it over —
/// the same name, in the same place, so nothing jumps. Under it the monthly listeners, then the
/// row the owner asked for: the subscribe key on the left, white until it is pressed and
/// translucent afterwards, and the two big keys on the right, where play wears the photograph's
/// own accent once this artist is what is playing.
///
/// Then the page proper: top songs as a compact grid of five rows of four with a way to see all
/// of them, the albums and singles rails from the same response, and — at the bottom — what is
/// already on the phone by this artist.
struct ArtistScreen: View {
    let browseID: String
    /// What the card that opened this said the artist was called. Shown until the page's
    /// own header arrives, so the title never reads as a blank bar.
    let title: String

    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var library: LocalLibrary
    @StateObject private var cache = StreamCache.shared

    @State private var page: RemoteArtist?
    @State private var hero: UIImage?
    @State private var accent: Color = Theme.accent
    @State private var isLoading = false
    @State private var error: String?
    @State private var showingAllSongs = false
    @State private var showingLibrary = false
    @State private var showingSingles = false
    @State private var singles: [RemoteAlbum]?
    @State private var singlesLoading = false

    @State private var subscribed = false
    @State private var subscribing = false
    @State private var subscribeNote: String?

    private var name: String {
        if let page, !page.name.isEmpty { return page.name }
        return title
    }

    /// The accent the page paints with — the photograph's own colour, or the app's when the
    /// photograph has none. Dark accents are not used for a filled key: a glyph the colour
    /// of the app's background needs a circle bright enough to carry it.
    private var keyTint: Color {
        PageAccent.isReadable(accent) ? accent : .white
    }

    /// "2.42M subscribers" is a sentence; "2.42M" is a number that fits in a capsule. The noun
    /// is dropped in every language this app has seen the line in.
    private var subscriberCount: String? {
        guard var text = page?.subscribers else { return nil }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let nouns = [
            "subscribers", "subscriber", "suscriptores", "suscriptor", "abonnés", "abonnenten",
            "iscritti", "inscritos", "inscrito", "abonnés", "prenumeranter", "abone",
        ]
        for noun in nouns where text.lowercased().hasSuffix(noun) {
            text = String(text.dropLast(noun.count)).trimmingCharacters(in: .whitespaces)
        }
        return text.isEmpty ? nil : text
    }

    /// True while what is playing is this artist, which is what turns the play key into the
    /// photograph's colour.
    private var playingThisArtist: Bool {
        guard let current = player.current else { return false }
        let wanted = Set(ArtistCredits.names(in: name).map { $0.lowercased() })
        let playing = Set(ArtistCredits.names(in: current.artistKey).map { $0.lowercased() })
        return !wanted.isEmpty && !playing.isDisjoint(with: wanted)
    }

    /// The hero is 380 points, so its facts and the bar share the range it gives.
    private var heroFade: (start: CGFloat, end: CGFloat) {
        StickyHeroMetrics.fadeRange(for: 380)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                StickyScrollTracker(space: "artist")

                StickyHero(image: hero, tint: Theme.background, height: 380, space: "artist") {
                    VStack(alignment: .leading, spacing: 4) {
                        Marquee(resetID: name) {
                            Text(name)
                                .font(.system(size: 34, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .frame(height: 44)

                        if let subtitle = page?.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.white.opacity(0.66))
                                .lineLimit(1)
                        }
                    }
                }

                keys
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 14)

                if let subscribeNote {
                    Text(subscribeNote)
                        .font(Theme.detail(11))
                        .foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 8)
                }

                content
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 18)
            }
        }
        .bottomContentInset()
        .background(Theme.background.ignoresSafeArea())
        // The two numbers are the hero's own: it starts fading its facts at 240 and has gone by
        // 305, and the bar fades in on exactly those, so the name is one thing moving rather
        // than two things cross-fading.
        .prismStickyHeader(
            title: name,
            subtitle: page?.subtitle,
            space: "artist",
            fadeStart: heroFade.start,
            fadeEnd: heroFade.end
        )
        .navigationBarHidden(true)
        .keepsSwipeBack()
        .sheet(isPresented: $showingSingles) {
            singlesSheet
        }
        .sheet(isPresented: $showingLibrary) {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(libraryTracks) { track in
                            Button {
                                player.play(track, in: libraryTracks)
                                showingLibrary = false
                            } label: {
                                TrackRow(track: track, isCurrent: player.current?.id == track.id)
                            }
                            .buttonStyle(.plain)
                            Divider().background(Theme.edge).padding(.leading, 52)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle("From your library")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { showingLibrary = false }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }
            }
            .navigationViewStyle(.stack)
        }
        .sheet(isPresented: $showingAllSongs) {
            NavigationView {
                ArtistSongsScreen(name: name, songs: page?.topSongs ?? [])
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showingAllSongs = false }
                                .font(Theme.detail(13))
                                .foregroundColor(Theme.accent)
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
        .onAppear {
            subscribed = SubscribedChannels.contains(browseID)
            load()
        }
    }

    // MARK: - Keys

    private var keys: some View {
        HStack(alignment: .center, spacing: 12) {
            subscribeKey
            Spacer(minLength: 8)
            // The same two sizes the album page uses — 46 for a secondary key, 58 for play —
            // and one row height for all three controls. The capsule and the circles used to be
            // three different heights, which is what read as three different rows.
            RoundIconButton(
                systemImage: "shuffle",
                size: 46,
                accessibility: "Mix"
            ) { mix() }
            BigPlayKey(isPlaying: playingThisArtist, tint: keyTint) { play(from: 0) }
        }
        .frame(height: 58)
    }

    /// The reference's subscribe key: a white capsule with the count inside, translucent once it
    /// has been pressed — never a redraw from scratch, so the count stays where it was.
    private var subscribeKey: some View {
        Button {
            toggleSubscribe()
        } label: {
            HStack(spacing: 5) {
                if subscribing {
                    ProgressView()
                        .scaleEffect(0.5)
                        .frame(width: 10, height: 10)
                } else {
                    Image(systemName: subscribed ? "checkmark" : "plus")
                        .font(.system(size: 9.5, weight: .bold))
                }
                // A control, not a heading: 11.5 points, and the count smaller still. The count
                // loses its noun — "2.42M subscribers" was wider than the two circles it shares
                // the row with, which is what made the capsule look wrong however small the
                // type got.
                Text(subscribed ? "Subscribed" : "Subscribe")
                    .font(.system(size: 11.5, weight: .semibold))
                if let count = subscriberCount {
                    Text(count)
                        .font(.system(size: 10.5, weight: .medium))
                        .opacity(0.65)
                        .lineLimit(1)
                }
            }
            .foregroundColor(subscribed ? Theme.textPrimary : Theme.background)
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .frame(height: 32)
            .background(
                Capsule()
                    .fill(subscribed ? Color.white.opacity(0.12) : Color.white)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(subscribed ? 0.20 : 0), lineWidth: 1)
            )
        }
        .buttonStyle(PressShrinkStyle())
        .disabled(subscribing)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if isLoading, page == nil {
            loadingRow
        } else if let error, page == nil {
            errorRow(error)
        } else if let page {
            VStack(alignment: .leading, spacing: 22) {
                if !page.topSongs.isEmpty {
                    topSongsBlock(page)
                }
                if !page.albums.isEmpty {
                    rail("Albums", page.albums)
                }
                if !page.singles.isEmpty {
                    rail(
                        "Singles and EPs",
                        page.singles,
                        onSeeAll: page.singlesMore == nil ? nil : { openSingles() }
                    )
                }
                libraryBlock
            }
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.7)
            Text("Loading…")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorRow(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") {
                self.error = nil
                load(force: true)
            }
            .font(Theme.detail(12))
            .foregroundColor(Theme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Top songs as the reference draws them. Every song shelf on the page is this one shelf, so
    /// \"From your library\" is the same thing with the phone's own songs in it.
    private func topSongsBlock(_ page: RemoteArtist) -> some View {
        let songs = Array(page.topSongs.prefix(20))
        return songShelf(
            title: "Top songs",
            count: songs.count,
            playAll: { play(from: 0) },
            seeAll: { showingAllSongs = true }
        ) { index in
            songRow(songs[index], index: index)
        }
    }

    /// A shelf of songs: a title, a \"Play all\" pill and a chevron, then the songs in columns of
    /// four rows that swipe sideways. The next column shows at the edge, which tells the reader
    /// there is more.
    private func songShelf<Row: View>(
        title: String,
        count: Int,
        playAll: @escaping () -> Void,
        seeAll: @escaping () -> Void,
        @ViewBuilder row: @escaping (Int) -> Row
    ) -> some View {
        // Each column is the positions of four songs in the list, so a song keeps its place in the
        // queue whichever column it sits in.
        let columns: [[Int]] = stride(from: 0, to: count, by: 4).map { start in
            Array(start..<min(start + 4, count))
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Text(title)
                    .font(Theme.title(22))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button(action: playAll) {
                    Text("Play all")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(PressShrinkStyle())
                Button(action: seeAll) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressShrinkStyle())
                .accessibilityLabel("See all")
            }

            // A page per column: one swipe moves exactly one column and stops there, as the
            // reference does. A free scroll drifts between columns and leaves the reader
            // between two sets of songs. Paging is the iOS 15 way, so it works on the floor.
            TabView {
                ForEach(columns.indices, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(columns[column], id: \.self) { position in
                            row(position)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.trailing, 8)
                    .tag(column)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: CGFloat(4 * 56 + 3 * 12))
        }
    }

    /// One song in a column: the sleeve, then the title and the artist, as the reference lists them.
    private func songRow(_ track: RemoteTrack, index: Int) -> some View {
        Button {
            play(from: index)
        } label: {
            HStack(spacing: 12) {
                RemoteArtwork(url: track.artworkURL, size: 56, radius: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(cache.isBusy(track.id))
        .opacity(cache.isBusy(track.id) ? 0.6 : 1)
        .playNextMenu { player.playNextOrStart(remote: track) }
    }

    /// The same row for a song on the phone: the same sleeve, title and artist, drawn the same way.
    private func libraryRow(_ track: Track, index: Int) -> some View {
        Button {
            player.play(track, in: libraryTracks)
        } label: {
            HStack(spacing: 12) {
                ArtworkView(image: track.artwork, size: 56, radius: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(track.artistKey)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .playNextMenu { player.playNextOrStart(track) }
    }

    /// A section title at the reference's size: large and bold, with the chevron that opens the
    /// whole list when there is one.
    private func sectionTitle(_ text: String, onSeeAll: (() -> Void)?) -> some View {
        HStack(alignment: .center) {
            Text(text)
                .font(Theme.title(22))
                .foregroundColor(Theme.textPrimary)
            Spacer(minLength: 0)
            if let onSeeAll {
                Button(action: onSeeAll) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textSecondary)
                }
                .buttonStyle(PressShrinkStyle())
            }
        }
    }

    /// A rail of records, drawn the way the reference draws them: large square sleeves, the
    /// title in bold, and the year or kind under it.
    private func rail(_ title: String, _ albums: [RemoteAlbum], onSeeAll: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(title, onSeeAll: onSeeAll)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(albums) { album in
                        NavigationLink(
                            destination: RemoteDestination(title: album.title, browseID: album.id)
                        ) {
                            VStack(alignment: .leading, spacing: 6) {
                                RemoteArtwork(url: album.artworkURL, size: 124, radius: 8)
                                Text(album.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(album.subtitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            .frame(width: 124, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    /// The bottom of the page: this artist, from the phone. The same shelf as Top songs.
    ///
    /// Liked songs from YouTube Music belong here too and will, once the like button exists —
    /// there is nothing honest to draw for them yet, and an empty shelf with a promise in it is
    /// worse than the local half on its own.
    @ViewBuilder
    private var libraryBlock: some View {
        let tracks = Array(libraryTracks.prefix(20))
        if !tracks.isEmpty {
            songShelf(
                title: "From your library",
                count: tracks.count,
                playAll: { player.play(tracks[0], in: tracks) },
                seeAll: { showingLibrary = true }
            ) { index in
                libraryRow(tracks[index], index: index)
            }
        }
    }

    private var libraryTracks: [Track] {
        let wanted = Set(ArtistCredits.names(in: name).map { $0.lowercased() })
        guard !wanted.isEmpty else { return [] }
        return library.tracks.filter { track in
            let names = Set(ArtistCredits.names(in: track.artistKey).map { $0.lowercased() })
            return !names.isDisjoint(with: wanted)
        }
    }

    // MARK: - Singles

    private func openSingles() {
        showingSingles = true
        loadSingles()
    }

    /// The whole catalogue of singles and EPs, from the rail's own \"See all\". Loaded once, when the
    /// list is first opened, and kept while the page is open.
    private func loadSingles() {
        guard singles == nil, !singlesLoading, let target = page?.singlesMore else { return }
        singlesLoading = true
        Task {
            let found = (try? await YTArtist.allSingles(target)) ?? []
            singles = found
            singlesLoading = false
        }
    }

    private var singlesSheet: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                if let singles, !singles.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 16, alignment: .top)], alignment: .leading, spacing: 20) {
                        ForEach(singles) { album in
                            NavigationLink(
                                destination: RemoteDestination(title: album.title, browseID: album.id)
                            ) {
                                VStack(alignment: .leading, spacing: 6) {
                                    RemoteArtwork(url: album.artworkURL, size: 124, radius: 8)
                                    Text(album.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text(album.subtitle)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(Theme.textTertiary)
                                        .lineLimit(1)
                                }
                                .frame(width: 124, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 12)
                } else if singlesLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else {
                    Text("Couldn't load the singles and EPs. Try again later.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textSecondary)
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 24)
                }
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Singles and EPs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { showingSingles = false }
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Data

    private func load(force: Bool = false) {
        guard !isLoading, force || page == nil else { return }

        // A page you already opened costs nothing — the same rule the collection pages
        // have had since the day they were added twice.
        if !force, let remembered = HomeFeed.shared.cachedArtist(browseID) {
            page = remembered
            Trace.mark("artist.cached \(remembered.topSongs.count)")
            Task { await loadHero(remembered.artworkURL) }
            return
        }

        isLoading = true
        error = nil
        Task {
            do {
                let found = try await YTArtist.page(browseID: browseID)
                page = found
                HomeFeed.shared.remember(found, for: browseID)
                await loadHero(found.artworkURL)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// The photograph and the colour it gives the page. One download, and the accent is
    /// computed from the same bytes: the page and the player should agree about a record.
    private func loadHero(_ url: URL?) async {
        if let colour = await PageAccent.color(for: url) { accent = colour }
        guard let data = await PageArtwork.data(for: url) else { return }
        hero = PageArtwork.image(data)
    }

    // MARK: - Acts

    /// The player opens on the tap, not on the first sound: resolving a catalogue track is
    /// a match, a stream URL and a download, and a row that sits still for that long reads
    /// as broken.
    private func play(from index: Int) {
        guard let page, page.topSongs.indices.contains(index) else { return }
        let all = page.topSongs
        player.prepare(cache.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }

    /// The same songs, in an order nobody chose. "Mix" is what the button in the reference
    /// app is called; what it does here is shuffle, and it does not pretend to be a radio.
    private func mix() {
        guard let page, !page.topSongs.isEmpty else { return }
        let all = page.topSongs.shuffled()
        player.prepare(cache.placeholder(for: all[0]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: 0, player: player) }
    }

    private func toggleSubscribe() {
        guard !subscribing else { return }
        let wanted = !subscribed
        subscribing = true
        subscribeNote = nil
        Task {
            let failure = await Subscriptions.set(wanted, channelID: browseID)
            if let failure {
                // Google's own sentence, in the place the button is.
                subscribeNote = failure
            } else {
                subscribed = wanted
                SubscribedChannels.remember(browseID, subscribed: wanted)
            }
            subscribing = false
        }
    }
}

/// The player's play key, at page size: white, and the artist's own colour once this artist is
/// what is playing. The owner's note was exact — "the play button whom when pressed should turn
/// into the accent of the artists photo".
struct BigPlayKey: View {
    let isPlaying: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(Theme.background)
                .frame(width: 58, height: 58)
                .background(Circle().fill(isPlaying ? tint : Color.white))
                .animation(.easeInOut(duration: 0.25), value: isPlaying)
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityLabel("Play")
    }
}
