import AVKit
import SwiftUI
import UIKit
import Perception

/// The player, in the shape of the record: a large cover with its own blur behind
/// it, and one panel holding everything you touch.
///
/// The cover is the biggest thing on the screen because the record is the point.
/// The controls sit in a single rounded panel underneath it — times flanking a
/// hairline scrubber, the title, the transport, and one row of quieter keys — so
/// nothing floats loose and nothing is oversized. Lyrics and the queue open over
/// the top from the three keys at the very bottom, which is where a thumb already
/// is.
struct NowPlayingView: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @ObservedObject private var dev = DevOptions.shared

    /// What the ink is decided from: the picture's own average, with the palette only
    /// breaking ties. See `PlayerInk.forCover`.
    private var coverInk: PlayerInk {
        let palette = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        let mean = CoverTone.meanLuminance(
            for: player.current?.artworkData,
            key: StreamCache.artworkKey(player.current?.id ?? "")
        )
        return PlayerInk.forCover(palette: palette, mean: mean, force: dev.inkForce)
    }

    var body: some View {
        WithPerceptionTracking {
            Group {
                if app.playerStyle == .appleMusic {
                    AppleMusicPlayerView()
                } else {
                    PlayerBody()
                }
            }
                // Above the body, which is the only place that works. An environment value
                // set inside a view's own body is visible to that view's children and not to
                // its own `@Environment` properties — `content` is a computed property of
                // `PlayerBody`, so every `ink.` inside it resolved at `PlayerBody`, and
                // `PlayerBody` was reading the default. The panel, the footer and the type
                // all stayed white over a pastel sleeve, which is exactly what "pastel and
                // very dark look the same" was.
                .environment(\.playerInk, coverInk)
                // Square edges: the card is the screen, not a floating sheet. The
                // slide animation is untouched — the shell still offsets it.
                .ignoresSafeArea(edges: .bottom)
    
        }
    }
}

// MARK: - Body

private struct PlayerBody: View {
    @Environment(\.playerInk) private var ink
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var downloads: DownloadStore
    /// Read, not observed: this only answers "do I own a page for this artist or album?",
    /// and the answer changes with the library, not with playback.
    @EnvironmentObject private var library: LocalLibrary
    @ObservedObject private var volume = SystemVolume.shared
    /// Observed for one reason: the covers for a queue of not-yet-played tracks arrive
    /// asynchronously, and the rows have to redraw when they do.
    @ObservedObject private var stream = StreamCache.shared
    /// Observed, not merely read: the lyrics knobs are tuned in the workbench and have to
    /// take effect on the screen they change, not on the next unrelated redraw.
    @ObservedObject private var dev = DevOptions.shared


    private enum Route { case lyrics, queue }

    /// True while the lyrics page covers the player. Written as a pattern match rather
    /// than `route == .lyrics` so it reads as a Bool without asking the enum to be
    /// Equatable, and so the animation key is a plain value.
    private var immersiveLyrics: Bool {
        if case .lyrics = route { return true }
        return false
    }

    @State private var route: Route?
    /// The top edge of the translucent panel, in the player's coordinate space.
    @State private var pillTop: CGFloat = 0
    /// The metadata sheet. Base layer for now: the facts the file already carries.
    @State private var showingInfo = false
    /// The lyric options bar, opened by the pen in the lyrics title row.
    @State private var lyricsOptionsOpen = false
    /// Observed so that choosing the BitChord style in the pen switches the page at once.
    @ObservedObject private var lyricsPrefs = LyricsPrefs.shared
    /// The which-recording question, when the catalogue offered more than one answer.
    @ObservedObject private var chooser = CandidateChooser.shared
    @ObservedObject private var ratings = TrackRatings.shared
    @State private var sheetDrag: CGFloat = 0
    /// How far the whole player is pulled down by a drag on the grab strip. Follows the finger.
    @State private var dismissDrag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrubFraction: Double?
    @State private var isClosing = false

    var body: some View {
        WithPerceptionTracking {
            // Parked off-screen, the player builds nothing: the container keeps its
            // identity so nothing is unmounted mid-interaction, but the tree behind
            // it must not redraw five times a second for nobody.
            if app.showPlayer || isClosing {
                // The ink comes from `NowPlayingView`, one level up: set here it reached the
                // children and never this struct's own `@Environment`.
                content
                    .sheet(isPresented: $showingInfo) {
                        if let track = player.current {
                            SongInfoScreen(track: track)
                        }
                    }
                    // Above everything the player draws: the question is about the song that is
                    // being fetched, and it is answered by looking at four rows, not by reading.
                    .overlay {
                        if let question = chooser.question {
                            CandidateChoiceOverlay(question: question)
                                .zIndex(2)
                        }
                    }
                    .animation(Motion.quick, value: chooser.question?.id)
            } else {
                Color.clear
            }
    
        }
    }

    @ViewBuilder
    private var content: some View {
        GeometryReader { geo in
            // The player draws under the status bar, so its own measurement
            // includes space the system owns. Subtract it before deciding
            // anything, or the footer hides behind the clock on an SE.
            let insets = ScreenMetrics.safeAreaInsets
            let usable = max(0, geo.size.height - insets.top - insets.bottom)
            let compact = usable < 640
            let side = compact ? 14.0 : 20.0

            // The cover gets what is left, not a share of the screen. An SE 1st
            // generation is 568 tall and the status bar takes 20 of it, so a
            // percentage was always going to be a coin toss — and a coin toss is
            // what cropped the panel off the bottom.
            let grabHeight: CGFloat = compact ? 16 : 22
            // A concrete square, not a flexible one. Flexible children in a stack
            // that already fills its parent is exactly how the cover ended up
            // drawn outside the layout and over the panel.
            let coverSide = max(96, min(geo.size.width - side * 2, usable * (compact ? 0.44 : 0.50)))

            ZStack {
                background(pillTop: pillTop)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    // With the lyrics open the artwork behind the lines softens, so they can be read.
                    .blur(radius: route == .lyrics ? CGFloat(DevOptions.shared.lyricsArtBlur) : 0)
                    // Blurring fades the edges of the layer to transparent, and the page underneath
                    // showed through the top and bottom. An opaque floor under it keeps the player whole.
                    .background(Theme.background)
                    .animation(Motion.gentle, value: route == .lyrics)
                if let track = player.current {
                    // Nothing here is given a fixed height except the grab band,
                    // and the cover is an aspect-ratio image inside a maximum.
                    // It can only ever get smaller, which is the only guarantee
                    // that matters on a 568-point screen. Forcing a frame on this
                    // stack was what pushed the panel off the right edge: the
                    // shell already owns the geometry, and a second opinion
                    // inside it fought the transition.
                    VStack(spacing: 0) {
                        // Lyrics are the one screen where the artwork answers a
                        // question nobody is asking. It fades rather than vanishes —
                        // the field behind it is already the record, abstracted — and
                        // it stops taking touches while invisible, so a tap on empty
                        // space cannot seek a hidden scrubber.
                        Group {
                            grabBand(height: grabHeight, travel: geo.size.height)
                            // With the cover backdrop on, the zoomed artwork behind the player
                            // is the cover: the square one is not drawn, and the space it had
                            // is given to the page.
                            // Only full screen artwork replaces the square. The cover backdrop is an
                            // extra layer behind the page and leaves the square where it is.
                            if app.playerFullscreenArt {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                cover(track, side: coverSide)
                            }
                            Spacer(minLength: compact ? 10 : 14)
                            panel(track, compact: compact)
                                .background(
                                    GeometryReader { proxy in
                                        Color.clear.preference(
                                            key: PillTopKey.self,
                                            value: proxy.frame(in: .named("player")).minY
                                        )
                                    }
                                )
                        }
                        .opacity(immersiveLyrics ? 0 : 1)
                        .scaleEffect(immersiveLyrics ? CGFloat(DevOptions.shared.lyricsScaleDown) : 1)
                        .allowsHitTesting(!immersiveLyrics)

                        Spacer(minLength: 0)
                        // With the lyrics open the queue, down and lyrics keys sit behind that pill:
                        // hidden, and not tappable through it.
                        footer(compact: compact)
                            .opacity(route == .lyrics ? 0 : (immersiveLyrics ? 0.35 : 1))
                            .allowsHitTesting(route != .lyrics)
                    }
                    .animation(
                        .easeInOut(duration: DevOptions.shared.lyricsFade),
                        value: immersiveLyrics
                    )
                    .padding(.horizontal, side)
                    .padding(.top, insets.top)
                    .padding(.bottom, max(4, insets.bottom * 0.3))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                } else {
                    VStack(spacing: 10) {
                        Text("Nothing Playing")
                            .font(Theme.title(17))
                            .foregroundColor(ink.secondary)
                        Button("Close") { close() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }

                if let route {
                    sheet(route, height: geo.size.height)
                        .transition(.move(edge: .bottom))
                        .zIndex(3)
                }
            }
            .coordinateSpace(name: "player")
            .onPreferenceChange(PillTopKey.self) { pillTop = $0 }
            // The whole player moves with the drag. Applied outside the named coordinate space, so the
            // measurements made inside it do not change while it moves.
            .offset(y: dismissDrag)
        }
    }

    // MARK: - Background

    /// The cover, blurred far past legibility, with the existing tint over it.
    /// The tint was doing the work alone before; the blur gives it something to
    /// sit on, so the top of the screen belongs to the record instead of to a
    /// flat gradient.
    /// The backdrop's wash is the record's own colours, not black.
    ///
    /// A dark tone pulled from the artwork deepens the background while staying part of
    /// the record; the inverse holds too — a very dark cover gets its lightest tone laid
    /// over it thinly, so the black stops being crushed. Black only survives as the
    /// fallback when the palette gives us nothing usable.
    private var extremes: (darkest: Color, lightest: Color, darkLum: CGFloat, lightLum: CGFloat) {
        let colors = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        let sorted = colors.sorted { luminance(of: $0) < luminance(of: $1) }
        let darkest = sorted.first ?? .black
        let lightest = sorted.last ?? .white
        return (darkest, lightest, luminance(of: darkest), luminance(of: lightest))
    }

    private var washColor: Color {
        let e = extremes
        // Very dark artwork: lift with its own lightest tone instead of burying it.
        return e.lightLum < 0.25 ? e.lightest : e.darkest
    }

    private var washAmount: Double {
        let e = extremes
        if e.lightLum < 0.25 { return 0.10 }   // dark cover: a thin veil of its pale tone
        if e.darkLum < 0.10 { return 0.55 }    // the record darkens itself
        if e.darkLum < 0.22 { return 0.70 }
        if e.darkLum < 0.34 { return 0.80 }
        return 0.92                            // pastel: its own dark tone fills the base
    }

    /// The one case where the app overrules the record.
    ///
    /// `dominant` can hand back six pale clusters, and the wash above then paints the
    /// record's own darkest tone at full strength — so if that tone is still pale, the
    /// player stops being a dark room: a light backdrop with light type on it. The
    /// owner's rule is that the backdrop stays dark, so here the app supplies the
    /// darkness, from the same blue-black the rest of the app is built on. 0.30 is where
    /// a "dark" tone stops being able to hold a dark room.
    private var darkVeil: Double {
        let darkest = extremes.darkLum
        guard darkest > 0.30 else { return 0 }
        return min(0.86, 0.34 + (darkest - 0.30) * 1.8)
    }

    private func luminance(of color: Color) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// The backdrop's gradient, taken from as much of the palette as the record offers.
    /// Two stops of a six-tone set is the same two colours drawn twice, which is why every
    /// sleeve moved the same amount: nowhere.
    private var backdropStops: [Color] {
        let sorted = (player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette)
            .sorted { luminance(of: $0) < luminance(of: $1) }
        let count = min(4, sorted.count)
        var stops: [Color] = []
        for index in 0..<count {
            let position = count <= 1
                ? 0
                : Double(index) * Double(sorted.count - 1) / Double(count - 1)
            let source = sorted[min(sorted.count - 1, Int(position.rounded()))]
            stops.append(source.opacity(index == 0 ? 0.62 : 0.74))
        }
        return stops + [Theme.background.opacity(0.96)]
    }

    /// Full screen artwork: the motion layers show only in the lower blur, so they never show
    /// through the sharp cover or its fade. Everywhere else the mask is solid, so nothing changes.
    private func fullscreenMotionMask() -> AnyView {
        guard app.playerFullscreenArt else { return AnyView(Color.black) }
        return AnyView(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.42),
                    .init(color: .black, location: 0.62),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func background(pillTop: CGFloat) -> some View {
        let blurred = app.playerBackdropBlur
            ? BlurredArt.image(forTrack: player.current, radius: CGFloat(DevOptions.shared.backdropBlur))
            : nil
        // The artwork stays as it was. The colour layers are masked by `mixSeam`, so the scrubber sets
        // how they meet the artwork: a hard edge at 0, a smooth blend at 1.
        let artworkOpacity: Double = 0.62
        return ZStack {
            // Opaque first, always. The player used to be a translucent card over
            // whatever tab you came from, which meant Home showed through the
            // record — nobody wants to see the page they left.
            Theme.background
            if let blurred {
                Image(uiImage: blurred)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .opacity(artworkOpacity)
                    .modifier(SlowDrift(active: app.playerBackdropMotion))
                    .mask(fullscreenMotionMask())
            }
            // The Apple Music shape: the cover, large and sharp, across the top of the screen. It
            // fades out over its lower part, so it turns into the blurred backdrop above the
            // controls rather than stopping at a hard edge.
            // The Apple Music shape: the cover, large and sharp, across the top of the screen. It
            // fades out over its lower part, so it turns into the blurred backdrop above the
            // controls rather than stopping at a hard edge. Its own switch: off gives the blurred
            // backdrop alone. Full screen artwork sits above it and does not switch it off.
            if app.playerBackdropCover && !DevOptions.shared.classicCoverBackdrop,
               let art = player.current?.artwork {
                CoverArtLayer(
                    art: art,
                    blurs: BlurredArt.fullscreenBlurs(
                        for: player.current?.artworkData,
                        key: StreamCache.artworkKey(player.current?.id ?? "")
                    ),
                    pillTop: pillTop,
                    growToPill: true
                )
                .transition(.opacity)
            }
            // The backup of the cover backdrop as it was before the artwork layer: the square
            // cover under the gradient. Kept behind a Dev Settings switch.
            if app.playerBackdropCover && DevOptions.shared.classicCoverBackdrop,
               let art = player.current?.artwork {
                GeometryReader { geo in
                    Image(uiImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.width)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 0.5),
                                    .init(color: .clear, location: 0.82),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .transition(.opacity)
            }
            LinearGradient(
                colors: backdropStops,
                startPoint: .top,
                endPoint: .bottom
            )
            // The wash yields to the veil. Two mechanisms darkening the same backdrop on
            // the same day would fight: a pale record's wash is a pale tone at 0.92, and
            // veiling that afterwards leaves neither the record nor the dark room.
            washColor.opacity(washAmount * (1 - darkVeil))
            // Above the wash and below the field: the record's hue survives underneath,
            // the field still moves on top, and the middle is dark either way.
            Theme.background.opacity(darkVeil)
            // Above the wash, not below it: drawn underneath, the gradient painted
            // over the moving colours and the field was invisible — which is exactly
            // what "i cant see it" was.
            // The moving colour field is gated by Backdrop motion, as it always was (since it was
            // added). The blurred artwork switch only controls the blurred cover above.
            // Off under full screen artwork for the same reason as the drift: its fade would show the
            // lights through the artwork.
            // Not under full screen artwork: there the lights are drawn over the blur inside the layer.
            if app.playerBackdropMotion && !app.playerFullscreenArt {
                // The field follows the same palette as the gradient now: it used to
                // bucket the artwork itself, so the two could disagree about the record.
                ColorField(
                    colors: player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
                )
                    // A pale record's field is drawn `plusLighter`, which would lift the
                    // veil straight back off — so it is damped in proportion. The veil is
                    // the one thing that has to survive.
                    .opacity(DevOptions.shared.fieldOpacity * (1 - darkVeil * 0.85))
                    .blendMode(.plusLighter)
                    .mask(mixSeam)
                    // The lights show across the whole player, cover backdrop included. The square
                    // cover sits above the background, so the lights are never drawn over the sleeve.
            }
            // Full screen artwork: drawn last, so nothing sits over it. The cover backdrop and the
            // motion are behind it.
            if app.playerFullscreenArt, let art = player.current?.artwork {
                CoverArtLayer(
                    art: art,
                    blurs: BlurredArt.fullscreenBlurs(
                        for: player.current?.artworkData,
                        key: StreamCache.artworkKey(player.current?.id ?? ""),
                        scale: DevOptions.shared.fullscreenBlur
                    ),
                    pillTop: pillTop,
                    growToPill: false,
                    zoom: CGFloat(DevOptions.shared.fullscreenZoom),
                    fadeEnd: CGFloat(DevOptions.shared.fullscreenFade),
                    motion: app.playerBackdropMotion ? AnyView(
                        ColorField(
                            colors: player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
                        )
                        .opacity(DevOptions.shared.fieldOpacity * (1 - darkVeil * 0.85))
                        .blendMode(.plusLighter)
                        .mask(mixSeam)
                    ) : nil)
            }
        }
        .ignoresSafeArea()
    }

    /// The Workbench "Artwork to colour" scrubber, as the shape of the join. The colour is kept fully
    /// on below the seam and off above it. At 0 the seam is a hard edge with no mixing; at 1 the colour
    /// fades in across the whole cover.
    private var mixSeam: some View {
        let mix = max(0, min(1, DevOptions.shared.backdropMix))
        let seam = 0.5
        let half = 0.001 + 0.499 * mix
        return LinearGradient(
            stops: [
                .init(color: .clear, location: max(0, seam - half)),
                .init(color: .black, location: min(1, seam + half)),
                .init(color: .black, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Cover

    /// The cover, as a flexible square. A fixed-size view plus a fixed-size screen
    /// is two decisions that can disagree; this is one that cannot.
    /// `ArtworkView` — the component the dock and every library row already use,
    /// so the cover cannot be laid out differently from the thumbnails that work.
    /// Hand-rolling it three times produced three different bugs.
    private func cover(_ track: Track, side: CGFloat) -> some View {
        ArtworkView(image: track.artwork, size: side, radius: 16)
            .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
            // The owner's second way into the metadata page: hold the cover. A song is
            // long-pressed on its picture, the way a phone long-presses anything it wants the
            // facts about — and the three dots in the keys row is the first.
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.45) { showingInfo = true }
    }

    /// Everything on this screen that is coloured comes from the cover — unless
    /// the switch in Settings says otherwise.
    private var accent: Color {
        app.coverAccentEnabled ? player.coverAccent : Theme.accent
    }

    // MARK: - Pages

    /// One line of the panel, as a link to its page.
    ///
    /// The artist and the album are links whether or not this device owns them: a catalogue
    /// track's artist is still an artist with a page, and a local file's artist is a name
    /// that YouTube Music can be asked about. The library's own page is handed along as the
    /// fallback for when the catalogue has nothing.
    private func pageLink(
        _ text: String,
        size: CGFloat,
        tone: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: size, weight: .bold))
                .foregroundColor(tone)
        }
        .buttonStyle(.plain)
    }

    /// The name that was pressed, not the line it sits on.
    ///
    /// A collaboration is one string in the metadata — "A, B" — and it used to be one link, so
    /// pressing B opened A. Each name is its own button now, and each one asks for its own page.
    /// Asks every source for this song at once and plays the highest-quality one, keeping the place
    /// in the song. Nothing changes when no source has a better one.
    private func upgradeQuality(_ track: Track) {
        guard let remote = RemoteAutoplay.shared.remote(forTrack: track.id) else {
            Trace.mark("quality: no source for \(track.title.prefix(18))")
            return
        }
        Trace.mark("quality: asking all sources for \(track.title.prefix(18))")
        Task {
            guard let best = await StreamCache.shared.highestStreamTrack(for: remote) else {
                Trace.mark("quality: no source answered for \(track.title.prefix(18))")
                return
            }
            await MainActor.run {
                guard best.bitrateKbps > track.bitrateKbps else {
                    Trace.mark("quality: \(track.bitrateKbps) kbps is already the best")
                    return
                }
                Trace.mark("quality: \(track.bitrateKbps) -> \(best.bitrateKbps) kbps")
                player.upgradeCurrent(to: best)
            }
        }
    }

    private func openArtist(named name: String, id: String? = nil) {
        // The channel the song's row links to, when it is the name that was pressed. Otherwise
        // the name is asked for, as before.
        if let id {
            Trace.mark("artist tap \(name) -> \(id)")
            app.openFromPlayer(PageRequest(
                title: name,
                group: library.artists.first { $0.id == name },
                browseID: id
            ))
            return
        }
        Trace.mark("artist tap \(name) -> search")
        app.openFromPlayer(PageRequest(
            title: name,
            group: library.artists.first { $0.id == name },
            lookup: .artist(name)
        ))
    }

    private func openAlbum(_ track: Track) {
        // A link from the song's own data is used only when the page it opens is titled as the
        // album is. Otherwise the song's own link is asked again for this one song, then the name
        // is searched. The name search has the same title check.
        Task {
            var candidates: [String] = []
            if let linked = track.albumID { candidates.append(linked) }
            if let videoID = track.videoID, let asked = await InnerTube.albumID(forVideo: videoID) {
                candidates.append(asked)
            }
            Trace.mark("album tap \(track.album) candidates \(candidates.count) \(candidates.joined(separator: ","))")
            for candidate in candidates {
                if let verified = await PageLookup.verifiedAlbum(candidate, album: track.album) {
                    await MainActor.run {
                        app.openFromPlayer(PageRequest(
                            title: track.album,
                            browseID: verified,
                            artworkData: track.artworkData
                        ))
                    }
                    return
                }
            }
            Trace.mark("album tap \(track.album) no page verified, searching by name")
            await MainActor.run { openAlbumByName(track) }
        }
    }

    private func openAlbumByName(_ track: Track) {
        // The album belongs to the first artist on the line; a collaboration is not a query.
        let artist = ArtistCredits.primary(in: track.artistKey)
        app.openFromPlayer(PageRequest(
            title: track.albumKey,
            group: library.albums.first { $0.id == track.albumKey },
            lookup: .album(artist: artist, album: track.albumKey),
            artworkData: track.artworkData
        ))
    }

    // MARK: - Panel

    private func panel(_ track: Track, compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            scrubber

            VStack(alignment: .leading, spacing: 3) {
                // A title too long for the panel moves rather than loses its end, which is
                // what every reference app does and what `.lineLimit(1)` was hiding.
                HStack(alignment: .center, spacing: 10) {
                    Marquee(resetID: track.id) {
                        Text(track.title)
                            .font(.system(size: compact ? 22 : 28, weight: .bold))
                            .foregroundColor(ink.primary)
                            .lineLimit(1)
                    }
                    .frame(height: (compact ? 22 : 28) * 1.3)

                    // No spacer: the line runs out to the like button, and its end blurs there.
                    RatingButton(
                        symbol: ratings.isLiked(track) ? "hand.thumbsup.fill" : "hand.thumbsup",
                        active: ratings.isLiked(track),
                        tint: accent,
                        accessibility: "Like"
                    ) {
                        ratings.rate(.like, for: track)
                    }

                    RatingButton(
                        symbol: ratings.isDisliked(track) ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                        active: ratings.isDisliked(track),
                        tint: accent,
                        accessibility: "Dislike"
                    ) {
                        let previous = ratings.rate(.dislike, for: track)
                        if app.skipOnDislike && DislikeSkipPolicy.shouldSkip(
                            previous: previous,
                            targetID: track.id,
                            currentID: player.current?.id
                        ) {
                            player.next()
                        }
                    }
                }

                let creditSize: CGFloat = compact ? 12.5 : 15
                let artists = ArtistCredits.names(in: track.artistKey)
                Marquee(resetID: track.id + track.artistKey + track.album) {
                    HStack(spacing: 5) {
                        ForEach(Array(artists.enumerated()), id: \.offset) { index, name in
                            if index > 0 {
                                Text(", ")
                                    .font(.system(size: creditSize, weight: .bold))
                                    .foregroundColor(ink.tertiary)
                            }
                            pageLink(name, size: creditSize, tone: ink.secondary) {
                                // Each artist on the song opens its own channel, the main one and the featured ones.
                                let linked = track.artistLinks[name] ?? (name == ArtistCredits.primary(in: track.artistKey) ? track.artistID : nil)
                                openArtist(named: name, id: linked)
                            }
                        }
                        if !track.album.isEmpty {
                            Text("—")
                                .font(.system(size: compact ? 12.5 : 15, weight: .bold))
                                .foregroundColor(ink.tertiary)
                            pageLink(
                                track.album,
                                size: creditSize,
                                tone: ink.tertiary
                            ) { openAlbum(track) }
                        }
                    }
                    .lineLimit(1)
                }
                .frame(height: (compact ? 12.5 : 15) * 1.4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transaction { $0.animation = nil }

            transport(compact: compact)
            lowerKeys(track, compact: compact)
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.top, compact ? 12 : 16)
        .padding(.bottom, compact ? 8 : 12)
        .frame(maxWidth: .infinity)
        .background(
            GlassSurface(
                radius: 22,
                tint: pillBase,
                strength: Glass.enabled ? DevOptions.shared.pillStrength : 0.94
            )
        )
        // The current lyric line, just above the pill: painted in the accent up to where the line has
        // been sung, grey after it. It sits in the gap above the pill, as BitChord's sits on its scrubber.
        .overlay(alignment: .top) {
            NowPlayingLyricLine(accent: accent, onOpen: {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { route = .lyrics }
            })
                .padding(.horizontal, 14)
                .frame(height: 14)
                .offset(y: -18)
        }
    }

    private func subtitle(_ track: Track) -> String {
        track.album.isEmpty ? track.artistKey : "\(track.artistKey) — \(track.album)"
    }

    /// The scrubber from the reference: elapsed on the left, what is left on the
    /// right, a hairline between them and no knob to grab. A knob that small was
    /// never hittable anyway; the whole line is the target.
    private var scrubber: some View {
        TimeScrubber(scrubFraction: $scrubFraction, accent: accent)
    }

    /// Transport on the left of the row, modes on the right — the reference's
    /// arrangement, and the one that keeps the play key where the thumb rests.
    private func transport(compact: Bool) -> some View {
        HStack(spacing: 0) {
            dimKey(systemImage: "backward.fill", size: compact ? 34 : 40) { player.previous() }
                .frame(maxWidth: .infinity)

            if player.isPreparing {
                ProgressView()
                    .scaleEffect(1.1)
                    .frame(width: compact ? 58 : 68, height: compact ? 58 : 68)
                    .frame(maxWidth: .infinity)
            } else {
                KeyButton(
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                    size: compact ? 58 : 68,
                    filled: true,
                    tint: accent
                ) { player.togglePlayPause() }
                .frame(maxWidth: .infinity)
            }

            dimKey(systemImage: "forward.fill", size: compact ? 34 : 40) { player.next() }
                .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                modeKey(
                    symbol: "shuffle",
                    active: player.shuffle,
                    size: compact ? 42 : 50
                ) { player.shuffle.toggle() }

                modeKey(
                    symbol: player.repeatMode.symbol,
                    active: player.repeatMode != .off,
                    size: compact ? 42 : 50
                ) {
                    switch player.repeatMode {
                    case .off: player.repeatMode = .all
                    case .all: player.repeatMode = .one
                    case .one: player.repeatMode = .off
                    }
                }
            }
            .padding(.leading, compact ? 6 : 10)
        }
        .frame(maxWidth: .infinity)
    }

    /// The row under the transport: where the sound is going, whether this track
    /// is kept offline, and the menu that holds everything quieter.
    private func lowerKeys(_ track: Track, compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 10) {
            HStack(spacing: 6) {
                AudioRouteButton()
                    .frame(width: compact ? 30 : 34, height: compact ? 30 : 34)
                LiquidScrubber(
                    value: volume.level,
                    onChange: { volume.set($0) },
                    accent: accent
                )
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(volumePillFill)
            .frame(maxWidth: .infinity)

            Button {
                if downloads.isDownloaded(track) {
                    downloads.remove(track)
                } else {
                    downloads.download([track])
                }
            } label: {
                Image(systemName: downloads.isDownloaded(track) ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundColor(downloads.isDownloaded(track) ? accent : ink.secondary)
                    .frame(width: compact ? 36 : 44, height: compact ? 32 : 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Section {
                    Text(track.techLine)
                    Button {
                        showingInfo = true
                    } label: {
                        Label("Song info", systemImage: "info.circle")
                    }
                    Button {
                        upgradeQuality(track)
                    } label: {
                        Label("Upgrade quality", systemImage: "arrow.up.circle")
                    }
                }
                Menu("Equalizer") {
                    ForEach(EqualizerPresets.all) { preset in
                        Button(preset.name) { player.equalizerPresetID = preset.id }
                    }
                }
                if player.sleepTimerActive {
                    if let minutes = player.sleepRemainingMinutes {
                        Text("Stops in \(minutes) min")
                    } else {
                        Text("Stops at end of track")
                    }
                    Button("Cancel Sleep Timer", role: .destructive) { player.clearSleepTimer() }
                } else {
                    Menu("Sleep Timer") {
                        Button("15 Minutes") { player.setSleep(minutes: 15) }
                        Button("30 Minutes") { player.setSleep(minutes: 30) }
                        Button("45 Minutes") { player.setSleep(minutes: 45) }
                        Button("1 Hour") { player.setSleep(minutes: 60) }
                        Button("End of Track") { player.setSleepEndOfTrack() }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundColor(ink.secondary)
                    .frame(width: compact ? 36 : 44, height: compact ? 32 : 38)
                    .contentShape(Rectangle())
            }
        }
        .background(SystemVolumeAnchor())
    }

    /// The footer in the reference's shape: queue, close, lyrics — the three
    /// things a thumb reaches for while the screen is already busy.
    private func footer(compact: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { route = .queue }
            } label: {
                footerKey("list.bullet", active: !player.upNext.isEmpty)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button(action: close) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(ink.secondary)
                    .frame(width: 64, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { route = .lyrics }
            } label: {
                footerKey("quote.bubble", active: player.lyrics != nil)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
        .frame(height: compact ? 38 : 46)
        .padding(.top, compact ? 2 : 4)
    }

    /// Chips that read on either panel: a hush of white on a dark one, of black on a
    /// pastel one. Hard-coded white was invisible the moment the ink inverted.
    /// The translucent capsule behind the volume bar. Drawn only when the workbench's
    /// \"Volume pill\" switch is on; off, the bar sits on the backdrop.
    @ViewBuilder
    private var volumePillFill: some View {
        if dev.volumePill {
            Capsule()
                .fill(chipFill)
                .overlay(Capsule().stroke(chipStroke, lineWidth: 1))
        } else {
            Color.clear
        }
    }

    /// The pills' own colour, with the cover's accent mixed in by the Workbench amount. Off with the
    /// cover-colour setting, it is the grey pill it always was.
    private var pillBase: Color {
        let base = ink.isLight ? Color(white: 0.93) : Theme.panel
        guard app.coverAccentEnabled else { return base }
        return base.mixed(player.coverAccent, DevOptions.shared.pillCover)
    }

    private var chipFill: Color {
        let strength = DevOptions.shared.pillTint
        return ink.isLight ? Color.black.opacity(strength) : Color.white.opacity(strength)
    }

    private var chipStroke: Color {
        let strength = min(1, DevOptions.shared.pillTint + 0.02)
        return ink.isLight ? Color.black.opacity(strength) : Color.white.opacity(strength)
    }

    private func footerKey(_ symbol: String, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .regular))
            .foregroundColor(active ? accent : ink.secondary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    /// Skip and previous: a small dim circle with no outline, like the mode keys. The
    /// play key is the only solid one.
    private func dimKey(systemImage: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.40, weight: .semibold))
                .foregroundColor(ink.secondary)
                .frame(width: size, height: size)
                .background(Circle().fill(chipFill))
                .contentShape(Circle())
        }
        .buttonStyle(PressShrinkStyle())
    }

    private func modeKey(symbol: String, active: Bool, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(active ? Theme.background : ink.secondary)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(active ? accent : chipFill)
                )
        }
        .buttonStyle(PressShrinkStyle())
    }

    // MARK: - Routes

    /// Lyrics and the queue rise from the bottom and leave the same way.
    ///
    /// They used to slide in from the right like a pushed page, which read as
    /// leaving the player even though the player was still playing underneath.
    /// A sheet that comes up over the record and goes back down keeps the record
    /// on screen and the gesture obvious.
    @ViewBuilder
    private func sheet(_ route: Route, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            // Over lyrics the field is the picture, so the scrim and the glass step
            // back rather than smothering it.
            Color.black.opacity(route == .lyrics ? 0.10 : 0.22)
                .ignoresSafeArea()
                .onTapGesture { dismissSheet() }

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.35))
                    .frame(width: 36, height: 4)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { dismissSheet() }
                    .gesture(sheetDismissDrag)

                HStack(spacing: 8) {
                    Text(route == .lyrics ? "Lyrics" : "Queue")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(ink.primary)
                    Spacer()
                    if route == .lyrics, let document = player.lyrics, !document.lines.isEmpty {
                        // In the title row, so it is level with "Lyrics" by construction.
                        LyricsPenButton(open: $lyricsOptionsOpen)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .contentShape(Rectangle())
                .gesture(sheetDismissDrag)

                if route == .lyrics {
                    lyricsPage
                } else {
                    queuePage
                }
            }
            .frame(height: height * 0.965)
            .frame(maxWidth: .infinity)
            // Everything in the sheet is composited as one layer and cut to the pill's shape, so no
            // row, drag or shadow can be drawn or touched outside the translucent pill.
            .background(GlassSurface(
                radius: 26,
                tint: pillBase,
                strength: route == .lyrics ? lyricsPane : (Glass.enabled ? 0.30 : 0.96),
                materialOpacity: route == .lyrics ? lyricsPaneMaterial : 1
            ))
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .offset(y: sheetDrag)
        }
        .ignoresSafeArea()
    }

    /// Dismisses the pill by a drag on its handle and title row only. On the whole pill it took every
    /// vertical swipe, so the queue and the lyrics could not scroll.
    private var sheetDismissDrag: some Gesture {
        DragGesture()
            .onChanged { value in
                sheetDrag = max(0, value.translation.height)
            }
            .onEnded { value in
                let threshold = DevOptions.shared.sheetDragThreshold
                if Double(value.translation.height) > threshold
                    || Double(value.predictedEndTranslation.height) > threshold * 1.7 {
                    dismissSheet()
                } else {
                    withAnimation(DockMotion.snapBack) { sheetDrag = 0 }
                }
            }
    }

    private func dismissSheet() {
        withAnimation(DockMotion.spring) {
            sheetDrag = 900
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            route = nil
            sheetDrag = 0
        }
    }

    /// The lyrics pane, 0…0.9. It used to change only the tint, over a material that was
    /// always fully there, so the bottom of the range looked like the top of it.
    private var lyricsPane: Double {
        let knob = DevOptions.shared.lyricsPanelTint
        return Glass.enabled ? min(1, knob) : min(1, knob + 0.5)
    }

    /// The material now travels with the knob: nothing at 0, about half at the default
    /// 0.16, full by 0.45. Past that the tint is what thickens.
    private var lyricsPaneMaterial: Double {
        guard Glass.enabled else { return 1 }
        return min(1, 0.15 + 1.9 * DevOptions.shared.lyricsPanelTint)
    }

    @ViewBuilder
    private var lyricsPage: some View {
        if let document = player.lyrics, !document.lines.isEmpty {
            Group {
                if lyricsPrefs.style == .bitchord {
                    // The BitChord panel, ported (Prism/App/Lyrics/BitChord). Its own list does the scrolling.
                    BitChordLyricsHost(
                        document: document,
                        trackKey: player.current.map { "\($0.id)" } ?? "",
                        player: player,
                        onSeek: { player.seek(to: $0) }
                    )
                } else {
                    LyricsPanelView(
                        document: document,
                        focusIndex: player.focusLineIndex,
                        tint: player.palette.first ?? Theme.accent,
                        onSeek: { player.seek(to: $0) },
                        optionsOpen: $lyricsOptionsOpen
                    )
                }
            }
            .padding(.horizontal, 22)
            .bottomContentInset(.fullBleed, breath: 10)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 24))
                    .foregroundColor(ink.tertiary)
                Text("No lyrics for this track")
                    .font(Theme.title(15))
                    .foregroundColor(ink.secondary)
                Text(player.onlineLyricsEnabled
                     ? "Embedded lyrics, a .lrc beside the audio, or an online source (LRCLIB, SimpMusic, Limusic) when the network is up."
                     : "Embedded lyrics and .lrc files only. Online lyrics are switched off.")
                    .font(Theme.body(12))
                    .foregroundColor(ink.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)

                if !player.onlineLyricsEnabled {
                    Button {
                        player.onlineLyricsEnabled = true
                    } label: {
                        Text("SEARCH ONLINE")
                            .font(Theme.micro(10))
                            .letterSpacing(1.2)
                            .foregroundColor(Theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .panel(radius: 8, fill: ink.isLight ? Color(white: 0.90) : Theme.panel)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The queue drag in progress: where the dragged song is now, the row it started from, how far
    /// the finger has moved it off its slot, and the height of one row.
    @State private var dragPos: Int?
    @State private var dragOrigin: Int?
    @State private var dragShift: CGFloat = 0
    @State private var rowHeight: CGFloat = 0

    private var queuePage: some View {
        ScrollViewReader { proxy in
            // A native list. Rows swipe left to remove; a long press drags a song to a new place.
            List {
                // Clears the list's own background; see `ClearListBackground`. A zero-height row.
                ClearListBackground()
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                // BitChord's queue layout: what was played, what is playing, then what is next. Only
                // the next songs can be dragged, removed or cleared.
                let now = player.queueIndex
                let played = Array(player.queue.indices.prefix(max(0, now)))
                let upcoming = player.queue.indices.filter { $0 > now }
                if !played.isEmpty {
                    queueHeading("Previously played")
                    ForEach(played, id: \.self) { index in
                        queueRow(track: player.queue[index], index: index)
                            .id(index)
                    }
                }
                if player.queue.indices.contains(now) {
                    queueHeading("Now playing")
                    queueRow(track: player.queue[now], index: now)
                        .id(now)
                }
                if !upcoming.isEmpty {
                    queueHeading("Next in queue", clearable: true)
                    ForEach(upcoming, id: \.self) { index in
                        queueRow(track: player.queue[index], index: index)
                            .id(index)
                    }
                }

                // At the bottom of the list: asks the radio for its next part when it shows.
                QueueMoreRow(accent: accent)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .environment(\.colorScheme, .dark)
            // Opening the queue lands on the song that is playing now, not the top of the list.
            .onAppear {
                Trace.mark("queue: open, \(player.queue.count) songs, playing \(player.queueIndex)")
                let now = player.queueIndex
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    guard player.queue.indices.contains(now) else { return }
                    proxy.scrollTo(now, anchor: .center)
                }
            }
            .onChange(of: player.queue.count) { count in
                Trace.mark("queue: now \(count) songs")
                player.resolveMissingAlbums()
            }
            .onAppear { player.resolveMissingAlbums() }
        }
    }

    /// A queue section's heading (BitChord's QueueHeading): a title, and Clear on the upcoming songs.
    private func queueHeading(_ title: String, clearable: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(Theme.title(15))
                .foregroundColor(ink.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if clearable, !player.upNext.isEmpty {
                Button("Clear") {
                    withAnimation(Motion.quick) { player.clearUpNext() }
                }
                .font(Theme.detail(13))
                .foregroundColor(accent)
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func queueRow(track: Track, index: Int) -> some View {
        let isCurrent = index == player.queueIndex
        let isUpcoming = index > player.queueIndex
        return HStack(spacing: 10) {
                // The handle says an upcoming song can be moved; the long press below does the moving.
                if isUpcoming {
                    Image(systemName: "line.3.horizontal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(ink.tertiary)
                        .frame(width: 16, height: 44)
                        .contentShape(Rectangle())
                        // The reorder lives on the handle only. On the whole row, its long press held
                        // the list's touches and stopped the queue from scrolling.
                        .simultaneousGesture(queueReorder(from: index))
                }
                ArtworkView(image: track.artwork, size: 42, radius: 7)
                // The text column takes what is left and cuts its own lines. Its width is set here,
                // not by the length of the title.
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(Theme.title(14))
                        .foregroundColor(isCurrent ? Theme.accent : ink.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(track.artistKey)
                        .font(Theme.body(11))
                        .foregroundColor(ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // A song the radio has not resolved yet has no length of its own. A dash says so;
                // 0:00 read as a song that is empty.
                Text(track.duration > 0 ? Fmt.time(track.duration) : "—")
                    .font(Theme.mono(9))
                    .foregroundColor(ink.tertiary)
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accent)
                }
                // Upcoming songs can also be removed from their own row, as BitChord's queue does.
                if isUpcoming {
                    Button {
                        withAnimation(Motion.quick) { player.removeFromQueue(at: index) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(ink.tertiary)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        .onTapGesture { player.jump(to: index) }
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .offset(y: dragPos == index ? dragShift : 0)
        .zIndex(dragPos == index ? 1 : 0)
        .background(GeometryReader { geo in
            Color.clear.onAppear { if rowHeight == 0 { rowHeight = geo.size.height } }
        })
        // Long press on the handle, then drag, to move a song among the upcoming ones. Each step is
        // committed as it happens, so letting go keeps the order. The playing song and the ones before
        // it do not move.
        // The playing song is not removed from here; the rest are.
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !isCurrent {
                Button(role: .destructive) {
                    withAnimation(Motion.quick) { player.removeFromQueue(at: index) }
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            }
        }
    }

    /// Long press, then drag. The song follows the finger, and each row it passes is a real move in the
    /// queue, so there is nothing to snap back on release.
    private func queueReorder(from index: Int) -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 8))
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                if dragOrigin == nil {
                    guard index > player.queueIndex else { return }
                    dragOrigin = index
                    dragPos = index
                }
                guard let origin = dragOrigin, let pos = dragPos else { return }
                let h = rowHeight > 0 ? rowHeight : 52
                let first = player.queueIndex + 1
                let last = player.queue.count - 1
                let steps = Int((drag.translation.height / h).rounded())
                let desired = min(max(origin + steps, first), last)
                if desired != pos {
                    withAnimation(Motion.quick) { player.moveUpcoming(from: pos, to: desired) }
                    dragPos = desired
                }
                // The song stays under the finger, whatever slot it is in now.
                dragShift = drag.translation.height - CGFloat(desired - origin) * h
            }
            .onEnded { _ in
                withAnimation(Motion.quick) {
                    dragPos = nil
                    dragOrigin = nil
                    dragShift = 0
                }
            }
    }

    // MARK: - Grab

    private func grabBand(height: CGFloat, travel: CGFloat) -> some View {
        ZStack(alignment: .top) {
            // The player follows the finger. The drag is measured in the window, which does not move: the
            // earlier attempts measured it in this view's own space, and the view moved with the touch, so
            // the movement read as nothing and the swipe always sprang back.
            PullDownHandle(
                onChanged: { translation in
                    dismissDrag = max(0, translation)
                    PlayerDrag.shared.progress = min(1, dismissDrag / max(1, travel))
                },
                onEnded: { translation, velocity in
                    let projected = translation + velocity * 0.12
                    if projected > 70 || velocity > 700 {
                        dropAndClose(to: travel)
                    } else {
                        withAnimation(reduceMotion ? DockMotion.reducedEase : DockMotion.snapBack) {
                            dismissDrag = 0
                            PlayerDrag.shared.progress = 0
                        }
                    }
                },
                onTap: { close() }
            )
            Capsule()
                .fill(Color.white.opacity(0.45))
                .frame(width: 34, height: 4)
                .padding(.top, 6)
                .allowsHitTesting(false)
        }
        .frame(height: height)
    }

    // MARK: - Close

    /// Dismissal is deferred by one runloop turn. Removing the view that owns
    /// the gesture inside the gesture's own callback is a crash on iOS 15.
    /// The drop after a drag: the player finishes going down on the close spring from where the finger
    /// let go, and only then is it closed, so the shell's own slide carries on from the bottom edge.
    private func dropAndClose(to travel: CGFloat) {
        guard !isClosing else { return }
        withAnimation(DockMotion.opening(reduced: reduceMotion)) {
            dismissDrag = travel
            PlayerDrag.shared.progress = 1
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + DockMotion.dropHold) {
            close()
        }
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        route = nil
        DispatchQueue.main.async {
            app.showPlayer = false
            // Keep the player drawn while the dock spring slides it down. Clearing `isClosing` at
            // once replaced the content with an empty view, so the slide had nothing to show.
            DispatchQueue.main.asyncAfter(deadline: .now() + DockMotion.closeHold) {
                isClosing = false
                // The player is parked off-screen by now, so the drag offset returns to zero unseen and the
                // player is in its place the next time it opens.
                var unanimated = Transaction()
                unanimated.disablesAnimations = true
                withTransaction(unanimated) {
                    dismissDrag = 0
                    PlayerDrag.shared.progress = 0
                }
            }
        }
    }
}

// MARK: - Output route

/// The system's own route picker, wearing this app's shape.
///
/// It has to be the system control: the list of outputs, and the act of switching
/// to one, belong to iOS. Wrapping it is the difference between a button that
/// works everywhere and a menu that pretends to.
struct AudioRouteButton: UIViewRepresentable {
    /// A `UIViewRepresentable` cannot read the ink environment cheaply from
    /// `makeUIView`, and a route glyph does not need to invert: it sits on the panel,
    /// which already follows the ink, so the app's own secondary tone is correct here.
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(Theme.textSecondary)
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor(Theme.textSecondary)
        uiView.activeTintColor = UIColor(Theme.accent)
    }
}

/// The elapsed bar, alone in a view that observes the clock.
///
/// Time used to publish from the player, so the whole player body rebuilt five times a
/// second to move two labels and a four-point bar. This view is the only thing that pays
/// for a tick now: when the time froze (nothing observing the clock) the app was visibly
/// smoother for exactly that reason — the redraw, not the arithmetic, was the cost.
/// Like or dislike beside the title. The active one takes the artwork's colour and settles in.
private struct RatingButton: View {
    let symbol: String
    let active: Bool
    let tint: Color
    let accessibility: String
    let action: () -> Void

    var body: some View {
        WithPerceptionTracking {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(active ? tint : .white)
                    .scaleEffect(active ? 1.12 : 1.0)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressShrinkStyle())
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: active)
            .accessibilityLabel(accessibility)
    
        }
    }
}

private struct TimeScrubber: View {
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @ObservedObject private var clock = PlaybackClock.shared
    @Binding var scrubFraction: Double?
    var accent: Color

    var body: some View {
        WithPerceptionTracking {
            let position = scrubFraction ?? player.progress
            let total = max(0, player.duration)
            LiquidScrubber(
                value: position,
                onChange: { fraction in
                    // Follows the finger, seeks nothing: one seek per frame was a
                    // decoder flush per frame, and it bought nothing visible because
                    // the bar was already under the touch.
                    scrubFraction = fraction
                },
                onCommit: { fraction in
                    player.seek(to: fraction * total)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        scrubFraction = nil
                    }
                },
                leftLabel: Fmt.time(position * total),
                rightLabel: "-" + Fmt.time(max(0, total - position * total)),
                accent: accent
            )
    
        }
    }
}


// MARK: - Queue: load more

/// The last row of the queue. When it shows, the radio's next part is asked for, so the queue keeps
/// growing as the listener reaches its end. A Load more button is there for when it does not.
private struct QueueMoreRow: View {
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @ObservedObject private var autoplay = RemoteAutoplay.shared
    var accent: Color

    var body: some View {
        WithPerceptionTracking {
            HStack {
                Spacer(minLength: 0)
                if autoplay.isLoadingMore {
                    ProgressView().scaleEffect(0.7)
                } else if autoplay.canLoadMore {
                    Button("Load more") {
                        Trace.mark("queue: load more tapped")
                        Task { await autoplay.loadMore(player: player) }
                    }
                    .font(Theme.micro(10))
                    .foregroundColor(accent)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 40)
            .onAppear {
                Trace.mark("queue: bottom reached, can load \(autoplay.canLoadMore), loading \(autoplay.isLoadingMore)")
                guard autoplay.canLoadMore, !autoplay.isLoadingMore else { return }
                Task { await autoplay.loadMore(player: player) }
            }
    
        }
    }
}

// MARK: - Now-playing lyric line

/// The lyric line being sung, drawn above the player pill. The part of it that has been sung is
/// painted in the accent; the rest stays grey. Shows nothing for untimed or missing lyrics.
private struct NowPlayingLyricLine: View {
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @ObservedObject private var clock = PlaybackClock.shared
    @ObservedObject private var dev = DevOptions.shared
    var accent: Color
    /// Opens the lyrics sheet. Tapping the line is the same as tapping the lyrics key.
    var onOpen: () -> Void = {}

    var body: some View {
        WithPerceptionTracking {
            if dev.showCurrentLine, let lyrics = player.lyrics, lyrics.isSynced,
               let index = player.focusLineIndex, lyrics.lines.indices.contains(index) {
                let line = lyrics.lines[index]
                let end = lyrics.lines.indices.contains(index + 1) ? lyrics.lines[index + 1].time : player.duration
                let span = max(0.5, end - line.time)
                let fraction = min(1, max(0, (player.currentTime - line.time) / span))
                ScrollingLyricText(text: line.text, fraction: fraction, accent: accent)
                    .id(index)
                    .transition(dev.showLineAnimation ? .opacity.combined(with: .move(edge: .bottom)) : .identity)
                    .animation(dev.showLineAnimation ? Motion.standard : nil, value: index)
                    // The line never leaves the pill: everything past its width is cut here.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture { onOpen() }
            } else {
                Color.clear
            }
    
        }
    }
}

/// One lyric line, drawn in the accent up to the sung part and grey after it. A line wider than the
/// pill scrolls sideways as the line is sung, so its end comes into view by the time it finishes.
///
/// The box takes the pill's width and no more. The text is laid out over the box at its full width, so it
/// never pushes the pill wider; the box cuts off what runs past its edge.
private struct ScrollingLyricText: View {
    let text: String
    let fraction: Double
    let accent: Color

    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    var body: some View {
        WithPerceptionTracking {
            let overflow = max(0, textWidth - boxWidth)
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16, alignment: .leading)
                .background(GeometryReader { geo in
                    Color.clear.preference(key: LyricBoxWidthKey.self, value: geo.size.width)
                })
                .overlay(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Text(text)
                            .foregroundColor(Color.white.opacity(0.6))
                        Text(text)
                            .foregroundColor(accent)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: textWidth * CGFloat(fraction))
                            }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: LyricTextWidthKey.self, value: geo.size.width)
                    })
                    .offset(x: -overflow * CGFloat(fraction))
                }
                .clipped()
                .onPreferenceChange(LyricTextWidthKey.self) { textWidth = $0 }
                .onPreferenceChange(LyricBoxWidthKey.self) { boxWidth = $0 }
    
        }
    }
}

private struct LyricTextWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct LyricBoxWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Makes the List it sits in transparent. iOS 15 has no `scrollContentBackground`, so the table's
/// own background is cleared once the table exists. Placed as a row, so its superview chain
/// reaches the table.
private struct ClearListBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            var node: UIView? = uiView
            while let current = node {
                if let table = current as? UITableView {
                    table.backgroundColor = .clear
                    table.backgroundView = nil
                    return
                }
                node = current.superview
            }
        }
    }
}
