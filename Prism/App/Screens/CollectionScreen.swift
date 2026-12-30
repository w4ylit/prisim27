import SwiftUI
import UIKit
import Perception

/// What a home card, a search row or a link opens: an album, a playlist, or a mood's shelf.
///
/// The top of the page is the record: its cover, blurred, dissolving into the album's own
/// colour, with a small sharp square of the same cover and the facts beside it — the name in
/// bold, the year and the number of songs, the artist's name under those. Below that, the
/// rows. They are names, not files: the engine resolves each as it reaches it, so pressing
/// play starts the first track immediately and leaves the rest to arrive on their own.
struct CollectionScreen: View {
    let title: String
    let browseID: String
    /// The cover the player was showing, when the page was opened from it.
    var artworkData: Data? = nil

    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var downloads: DownloadStore
    @StateObject private var cache = StreamCache.shared

    @State private var tracks: [RemoteTrack] = []
    /// The artist on a row. A song whose own artist did not come through takes the page's artist,
    /// so a row never reads as a bare title on a page that knows who made it.
    private func rowArtist(_ track: RemoteTrack) -> String {
        let own = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty, own != "Unknown Artist" { return own }
        return pageArtist
    }

    /// The artist the page's rows share, for when the header did not come through: the header's own
    /// name first, then the artist most of the rows name. Empty when nothing names one.
    private var pageArtist: String {
        let named = header?.artistName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !named.isEmpty { return named }
        var counts: [String: Int] = [:]
        for track in tracks {
            let name = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, name != "Unknown Artist" { counts[name, default: 0] += 1 }
        }
        return counts.max { $0.value < $1.value }?.key ?? ""
    }

    /// The record's name for its rows: the header's, or on an album page whose header did not come
    /// through, the title the page was opened with. Empty for a playlist or a mix.
    private var pageAlbum: String {
        if let header { return header.isAlbum ? header.title : "" }
        return browseID.hasPrefix("MPRE") ? title : ""
    }

    /// A row as the audio matcher should see it. A row whose own artist or album did not come
    /// through used to be searched by its title alone, which is how an album reading "unknown
    /// artist" found no recording and would not play. The page's artist and, for a record, its
    /// title stand in for what the row lacks.
    private func playable(_ track: RemoteTrack) -> RemoteTrack {
        let artist = rowArtist(track)
        let album = track.album.isEmpty ? pageAlbum : track.album
        // A song on a release's own page belongs to that page. A row whose link did not come
        // through (common on a single's page) would otherwise have no album to open from the
        // player, and the name search cannot find a single.
        let albumID = track.albumID ?? (browseID.hasPrefix("MPRE") ? browseID : nil)
        guard artist != track.artist || album != track.album || albumID != track.albumID else { return track }
        return RemoteTrack(
            id: track.id,
            title: track.title,
            artist: artist,
            album: album,
            duration: track.duration,
            artworkURL: track.artworkURL,
            albumID: albumID
        )
    }

    /// The page's own header, when YouTube Music sends one. Albums, playlists and mixes
    /// all answer with a cover, a title and two lines of metadata; the list is what the
    /// page used to be, and it is the least of it.
    @State private var header: CollectionHeader?
    @State private var hero: UIImage?
    @State private var accent: Color = Theme.accent
    @State private var isLoading = false
    /// Whether the artists of an album with more than one are listed under the pill.
    @State private var creditsOpen = false
    @State private var error: String?
    /// The album key's two halves: the work while it happens, and the fact once it is done.
    @State private var savingAlbum = false
    @State private var didSaveAlbum = false

    /// The album's colour, or white when that colour is too dark to carry a dark glyph.
    private var keyTint: Color {
        PageAccent.isReadable(accent) ? accent : .white
    }

    /// The hero is 340 points, so its facts and the bar share the range it gives.
    private var heroFade: (start: CGFloat, end: CGFloat) {
        StickyHeroMetrics.fadeRange(for: 340)
    }

    var body: some View {
        WithPerceptionTracking {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    StickyScrollTracker(space: "collection")

                    // The record is part of the page, like the buttons under it: it scrolls with them.
                    facts
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 84)

                    if !tracks.isEmpty {
                        controls
                            .padding(.horizontal, Theme.gutter)
                            .padding(.top, 16)
                            // While the artists are listed, the buttons under the pill step back: blurred
                            // and out of reach until the list is closed.
                            .blur(radius: creditsOpen ? 8 : 0)
                            .opacity(creditsOpen ? 0.45 : 1)
                            .allowsHitTesting(!creditsOpen)
                            .animation(Motion.quick, value: creditsOpen)
                    }

                    rows
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, 18)
                }
                // The sleeve's colour runs the whole length of the page and fades to black at the foot.
                .background(alignment: .top) { AlbumWash(image: hero, tint: accent) }
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            // The hero is 340 points tall, so its facts go between 200 and 265 — and the bar has
            // the same two numbers, which is what keeps the hand-off seamless.
            .prismStickyHeader(
                title: header?.title ?? title,
                subtitle: header?.artistName,
                space: "collection",
                fadeStart: heroFade.start,
                fadeEnd: heroFade.end
            )
            .navigationBarHidden(true)
            .keepsSwipeBack()
            .onAppear(perform: load)
    
        }
    }

    // MARK: - Header

    /// The record, as YouTube Music draws one: its own square, sharp, centred over a blurred
    /// copy of itself, the name under it, then the facts.
    ///
    /// This replaced a small square beside three lines of text at the bottom of the hero, which
    /// was tidy and read as a list row rather than a record. A cover you can look at is the
    /// thing an album page is for — everything under it is annotation.
    private var facts: some View {
        VStack(spacing: 12) {
            RemoteArtwork(url: coverURL, size: 176, radius: 10)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)

            Marquee(resetID: header?.title ?? title, centred: true) {
                Text(header?.title ?? title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            .frame(height: 27)
            .padding(.horizontal, 10)

            factsLine
        }
        // Centred, and only as wide as the page: the cover does not stretch and the facts do
        // not wrap around it.
        .frame(maxWidth: .infinity)
    }

    /// The page's own cover: the header's sleeve, or the first row's when a response arrives
    /// without one.
    private var coverURL: URL? {
        header?.artworkURL ?? tracks.first?.artworkURL
    }

    /// The owner's line, in the owner's order: the artist in bold, a dot, then what the record
    /// is, the year it came out, and how many songs are on it — `BoldArtist · Album · 2016 · 12
    /// songs`. Each artist is still its own link, and still not underlined.
    private var factsLine: some View {
        let kind = header?.kindLabel ?? ""
        let tail = [kind, header?.year ?? "", header?.songCount ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let artists = ArtistCredits.names(in: header?.artistName ?? "")
        return VStack(spacing: 10) {
            if artists.count > 1 {
                // More than one artist: a pill that opens in place, listing them with their photos.
                creditsPill(artists)
                    .task(id: artists.joined(separator: "|")) {
                        // Their photos are fetched as the album opens, not when the pill is tapped.
                        CreditedArtistPhotos.shared.prefetch(artists)
                    }
                if !tail.isEmpty {
                    Text(tail)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            } else {
                HStack(spacing: 5) {
                    ForEach(Array(artists.enumerated()), id: \.offset) { index, name in
                        if index > 0 {
                            Text(", ")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.5))
                        }
                        NavigationLink(
                            destination: LookupScreen(
                                request: PageRequest(title: name, lookup: .artist(name))
                            )
                        ) {
                            Text(name)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        .buttonStyle(.plain)
                    }

                    if !artists.isEmpty, !tail.isEmpty {
                        Text("·")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.45))
                    }

                    if !tail.isEmpty {
                        Text(tail)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.62))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
            }
        }
        // One centred line that shrinks to fit the page, rather than cutting a long artist name
        // or the year and song count off the end.
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    /// The translucent pill for an album with several artists: "Multiple artists" in bold with an
    /// arrow. Pressed, it opens in place, and each artist is a row with a circle and an arrow.
    /// No dividers between the rows.
    private func creditsPill(_ artists: [String]) -> some View {
        VStack(spacing: 12) {
            Button {
                withAnimation(Motion.quick) { creditsOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("Multiple artists")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.75))
                        .rotationEffect(.degrees(creditsOpen ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.white.opacity(0.10)))
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)

            if creditsOpen {
                VStack(spacing: 12) {
                    ForEach(artists, id: \.self) { name in
                        NavigationLink(
                            destination: LookupScreen(request: PageRequest(title: name, lookup: .artist(name)))
                        ) {
                            HStack(spacing: 12) {
                                CreditedArtistAvatar(name: name, size: 36)
                                Text(name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.6))
                            }
                            .frame(width: 240)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Theme.cardPadding)
                // The list sits in its own translucent pill, so it reads as part of the same control.
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                )
                .transition(.opacity)
            }
        }
    }

    /// The reference's action row, centred: the record's key on the left, play in the middle at
    /// the size the page gives it, mix on the right.
    private var controls: some View {
        HStack(spacing: 18) {
            CollectionDownloadKey(
                saving: savingAlbum,
                saved: albumSaved,
                tint: keyTint,
                size: 46
            ) { saveAlbum() }

            RoundIconButton(
                systemImage: "play.fill",
                size: 58,
                filled: true,
                tint: keyTint,
                accessibility: "Play"
            ) { play(from: 0) }

            RoundIconButton(systemImage: "shuffle", size: 46, accessibility: "Mix") { mix() }
        }
        .frame(maxWidth: .infinity)
        // One row height for the three keys, on purpose: a 44, a 58 and a 46 centred on each
        // other is three sizes doing a job that wants two.
        .frame(height: 58)
    }

    // MARK: - Rows

    @ViewBuilder
    private var rows: some View {
        if isLoading, tracks.isEmpty {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("Loading…")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if let error, tracks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(error)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { load() }
                    .font(Theme.detail(12))
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
        } else if tracks.isEmpty, !isLoading {
            Text("Nothing to show here.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        } else {
            ListStack(spacing: 0) {
                ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                    Button {
                        play(from: index)
                    } label: {
                        // Numbered rather than thumbnailed: every row of a record wears the
                        // same cover, so ten copies of it in a column say nothing and cost a
                        // download each. The number is the position in the record, which is
                        // the one thing a row on this page knows that a row elsewhere does not.
                        HStack(spacing: 12) {
                            Text("\(index + 1)")
                                .font(Theme.mono(11))
                                .foregroundColor(Theme.textTertiary)
                                .frame(width: 20, alignment: .center)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(rowArtist(track))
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
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .remoteSongMenu(track)
                    Divider().background(Theme.edge).padding(.leading, 32)
                }
            }
        }
    }

    // MARK: - Data

    private func load() {
        guard !isLoading, tracks.isEmpty else { return }

        // Coming back to a page you already opened costs nothing.
        if let remembered = HomeFeed.shared.cachedCollection(browseID) {
            header = remembered.header
            tracks = remembered.tracks
            Trace.mark("collection.cached \(remembered.tracks.count)")
            Task { await loadHero(remembered.header?.artworkURL, key: browseID) }
            return
        }

        isLoading = true
        error = nil
        Task {
            do {
                let started = Date()
                let found = try await YTMusicHome.collection(browseID: browseID)
                Trace.mark("collection page \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                header = found.header
                tracks = found.tracks
                HomeFeed.shared.remember(found, for: browseID)
                if found.tracks.isEmpty { error = "YouTube Music returned nothing for this." }
                await loadHero(found.header?.artworkURL, key: browseID)
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }

    /// The blurred cover and the page's colour, from one download. The blur is rendered once
    /// per cover by `BlurredArt`, which is the same cache the player's backdrop uses — a
    /// page that blurred its own cover on every redraw would be a page that stutters.
    ///
    /// The cover is the page's **own**: the header's sleeve, and when a response comes without
    /// one — which happens on some album pages, where the sleeve is only on the rows — the
    /// first row's. What is never used is anything from the artist: an album page wearing the
    /// artist's photograph is a page that cannot tell you which record you are looking at.
    private func loadHero(_ url: URL?, key: String) async {
        if let own = artworkData {
            // The player's cover is the record's own, so it wins over anything the page finds.
            let ownKey = "own:" + key
            if let colour = PageAccent.color(for: own, key: ownKey) { accent = colour }
            hero = PageArtwork.blurred(own, key: ownKey, radius: 40)
            return
        }
        let cover = url ?? tracks.first?.artworkURL
        if let colour = await PageAccent.color(for: cover) { accent = colour }
        guard let data = await PageArtwork.data(for: cover) else { return }
        hero = PageArtwork.blurred(data, key: key, radius: 40)
    }


    private func play(from index: Int) {
        guard tracks.indices.contains(index) else { return }
        let all = tracks.map(playable)
        player.prepare(cache.placeholder(for: all[index]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: index, player: player) }
    }

    /// Whether every song on this page is already on the device. Asked by artist and title,
    /// because that is what a page knows before it has resolved a single row.
    private var albumSaved: Bool {
        guard !tracks.isEmpty else { return false }
        if didSaveAlbum { return true }
        let wanted = Set(tracks.map { DownloadStore.key(artist: $0.artist, title: $0.title) })
        return wanted.isSubset(of: downloads.downloadedKeys())
    }

    /// The album's key, at page size: grey while the album is being fetched, the record's own
    /// colour once the last song has landed. Nothing else on the page changes — the owner asked
    /// for the state to live on the key, not in a progress bar over the list.
    private func saveAlbum() {
        guard !savingAlbum, !tracks.isEmpty else { return }
        guard !albumSaved else { return }
        let placeholders = tracks.map { cache.placeholder(for: $0) }
        savingAlbum = true
        Task {
            await downloads.downloadAndWait(placeholders)
            savingAlbum = false
            didSaveAlbum = true
        }
    }

    private func mix() {
        guard !tracks.isEmpty else { return }
        let all = tracks.map(playable).shuffled()
        player.prepare(cache.placeholder(for: all[0]))
        app.showPlayer = true
        Task { await RemoteAutoplay.shared.play(all, startingAt: 0, player: player) }
    }
}

/// An album's download key: the same circle as the page's other two keys, not a slab of the
/// record's colour.
///
/// The owner's correction was exact — it should look like the shuffle key, keep only the arrow,
/// and turn *the icon* into the record's accent when the album is here, not the whole button.
/// So: the family's translucent fill and hairline, `arrow.down` on top of it, the glyph grey
/// while it works and the sleeve's colour once the last song has landed. A turning dial replaces
/// the glyph while the record is being fetched, which is a dozen matches and a dozen downloads
/// and long enough that a key with no state in it reads as broken.
struct CollectionDownloadKey: View {
    let saving: Bool
    let saved: Bool
    let tint: Color
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        WithPerceptionTracking {
            Button(action: action) {
                ZStack {
                    Circle().fill(Color.white.opacity(0.10))
                    Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    if saving {
                        ProgressView()
                            .scaleEffect(0.62)
                            .progressViewStyle(CircularProgressViewStyle(tint: Theme.textPrimary))
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: size * 0.36, weight: .bold))
                            .foregroundColor(saved ? tint : Theme.textPrimary)
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
            }
            .buttonStyle(PressShrinkStyle())
            .animation(Motion.quick, value: saved)
            .animation(Motion.quick, value: saving)
            .accessibilityLabel(saved ? "Downloaded" : "Download album")
            .disabled(saving || saved)
    
        }
    }
}
