import SwiftUI
import Perception

/// The shell: custom tab bar (Crest's uppercase bar), the now-playing dock
/// riding above it, and the player card that rises over everything.
///
/// No `TabView`: a custom bar keeps the 320pt width under control and lets the
/// dock sit exactly where it does in the reference apps.
struct RootShell: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var network: NetworkStatus
    @EnvironmentObject private var downloads: DownloadStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the selected tab has scrolled. The bar at the top reads it.
    @StateObject private var chrome = TabChrome.shared
    /// Observed so that when the tab bar and mini player are measured, the height every page
    /// reserves is recalculated. Without this the pages kept the first guess until they were
    /// reopened, so the end of a list could sit under the bar on the first visit.
    @ObservedObject private var measured = DevOptions.shared

    var body: some View {
        WithPerceptionTracking {
            ZStack(alignment: .bottom) {
                Theme.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    if !network.isOnline {
                        offlineBanner
                    }
                    content
                        // What the chrome actually covers, handed to every page so each one can
                        // reserve it itself. `+ BottomInset.float` is the 4pt the bar floats above
                        // the safe-area boundary — applied after the height is measured, so it is
                        // invisible to `Measure` and has to be added here.
                        .environment(\.shellChromeHeight, overlaySpace + BottomInset.float)
                        // The strip over Search, the only tab still on the shell's chrome. Every other
                        // tab wears its own bar through `prismStickyTabHeader`.
                        .overlay(alignment: .top) {
                            if app.selectedTab == .search {
                                StickyTabBar(title: app.selectedTab.title, depth: chrome.depth)
                            }
                        }
                }
                // **One** reservation, not two.
                //
                // The chrome was being insetted twice — once on this container and once on each
                // screen inside it — which bought every scroll view in the app an empty band of
                // exactly one tab bar's height at the end. `safeAreaInset` on the container never
                // reached the screens' own scroll views anyway (that was the original bug), so
                // the duplicate bought nothing and cost a band. The per-screen inset in `tab(_:_:)`
                // is the one that works; this is the one that went.

                VStack(spacing: 8) {
                    if player.current != nil && !app.showPlayer {
                        MiniDock()
                            .background(Measure(key: "dock", out: \.measuredDock))
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    TabBar()
                        .background(Measure(key: "tabs", out: \.measuredTabs))
                }
                .background(Measure(key: "chrome", out: \.measuredChrome))
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
                .animation(.spring(response: 0.32, dampingFraction: 0.9), value: player.current?.id)
                // 20 redraws a second for the open player, two for the mini dock's bar.
                .onChange(of: app.showPlayer) { open in
                    if player.isPlaying {
                        PlaybackClock.shared.start(interval: open ? 1.0 / 5.0 : 1.0 / 2.0)
                    }
                }

                FPSBadge()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)

                // The player is mounted once and never removed. Closing it used to
                // unmount a view that owns the very DragGesture being used, which
                // is a hard crash on iOS 15 — and no amount of deferring the state
                // change fixed it, because the unmount itself was the problem.
                // Instead it parks off-screen and stops taking touches.
                // The dim behind the open player, as BitChord's dock has it. It sits under the player and
                // takes no touches, so the shell still stops taking them as it did.
                Color.black
                    .opacity(app.showPlayer ? DockMotion.scrimAlpha : 0)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .animation(DockMotion.opening(reduced: reduceMotion), value: app.showPlayer)

                GeometryReader { geo in
                    NowPlayingView()
                        .offset(y: app.showPlayer ? 0 : geo.size.height)
                        .allowsHitTesting(app.showPlayer)
                        .accessibilityHidden(!app.showPlayer)
                }
                .zIndex(2)
                .ignoresSafeArea()
            }
            .animation(DockMotion.opening(reduced: reduceMotion), value: app.showPlayer)
            .onChange(of: player.current?.id) { _ in
                // A new track started: fold it into Home's numbers and history.
                if let track = player.current {
                    QualityUpgrade.trackStarted(track, player: player)
                    app.recordPlay(track)
                    // Signed in, the play goes to the account's YouTube Music history.
                    PlayHistory.shared.trackStarted(videoID: PlayHistory.videoID(for: track)) {
                        (position: player.currentTime, playing: player.isPlaying)
                    }
                    // If this track came from YouTube Music's queue, resolve the one
                    // after it now, while this one plays.
                    RemoteAutoplay.shared.trackStarted(track, player: player)
                }
            }
            .onChange(of: library.tracks.count) { _ in
                // The library just loaded (or grew): bring back the last track,
                // paused, so the dock is never empty on launch.
                player.restoreLast(from: library.tracks)
            }
            .onChange(of: network.isOnline) { online in
                // Offline, the app is a player for what is already here: Home is
                // meaningless without a network, so it is not where you land.
                if !online, app.selectedTab == .home {
                    app.selectedTab = .library
                }
            }
            .onChange(of: downloads.tracks.count) { _ in
                library.mergeDownloads(downloads.tracks)
            }
            .onChange(of: library.tracks.count) { _ in
                // A scan replaces the library wholesale; downloads live outside it
                // and have to be folded back in each time.
                library.mergeDownloads(downloads.tracks)
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active { player.persistPosition() }
            }
            .sheet(isPresented: $app.showSettings) {
                SettingsSheet()
            }
            .onAppear {
                // The Settings tab is gone; a start on it lands on Home instead.
                if app.selectedTab == .settings { app.selectedTab = .home }
                chrome.focus(app.selectedTab)
            }
            .onChange(of: app.selectedTab) { tab in
                chrome.focus(tab)
            }
            .onChange(of: player.isPlaying) { playing in
                if !playing, let current = player.current {
                    app.recordListening(min(player.currentTime, current.duration), track: current)
                }
            }
    
        }
    }

    /// Quiet, and only says the one thing that matters.
    private var offlineBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 10, weight: .semibold))
            Text(downloads.tracks.isEmpty
                 ? "Offline — no downloads yet"
                 : "Offline — playing what is downloaded")
                .font(Theme.micro(10))
                .letterSpacing(0.6)
            Spacer(minLength: 0)
        }
        .foregroundColor(Theme.textTertiary)
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(Theme.panel.opacity(0.6))
    }

    /// Every tab stays mounted; switching is opacity, not replacement.
    ///
    /// Rebuilding the screen on each tap threw away its scroll position, its
    /// search text and its results — which is why Search felt like it reset and
    /// why switching stuttered: four `NavigationView`s were being torn down and
    /// built again per tap.
    /// What the dock, the tab bar and the mini player cover at the bottom of the
    /// screen. One number, used by both the padding and the inset.
    private var overlaySpace: CGFloat {
        // Exactly the chrome, to the point. The measured figure already includes the
        // bar's own bottom padding; adding slack to it is the band the owner keeps
        // seeing, and combined with SE's zero bottom safe area there is nothing else
        // left to explain a gap of that size.
        let measured = DevOptions.shared.measuredChrome
        if measured > 20 { return measured }
        return declaredSpace
    }

    private var declaredSpace: CGFloat {
        // Exactly the chrome: the tab bar always, the mini player only while one is
        // showing. The old +26 was slack that read as an empty band under every tab.
        Theme.tabBarHeight
            + (player.current != nil ? Theme.dockHeight : 0)
    }

    private var content: some View {
        ZStack {
            tab(HomeScreen(), .home)
            tab(LibraryScreen(), .library)
            tab(DiscoverScreen(), .discover)
            tab(SearchScreen(), .search)
        }
    }

    private func tab<Content: View>(_ view: Content, _ which: ShellTab) -> some View {
        let selected = app.selectedTab == which
        return view
            // No reservation here any more. It lived on the screen, which meant a page pushed
            // from the screen did not always inherit it — and it was the second attempt at the
            // same idea. Every page reserves its own bottom now (`bottomContentInset`), from the
            // height the shell publishes above.
            .opacity(selected ? 1 : 0)
            .allowsHitTesting(selected)
            .accessibilityHidden(!selected)
            .zIndex(selected ? 1 : 0)
    }
}

// MARK: - Tab bar

/// Crest's bar: uppercase, letter-spaced labels under 18pt glyphs, the active
/// one in the accent colour, sitting in a rounded panel.
/// Reports a view's real height into the workbench and to the console.
///
/// `Theme.dockHeight` and `Theme.tabBarHeight` are declarations about layout; this is
/// what the views actually measure to. When the two disagree, the reserved space is
/// wrong and every screen pays for it.
struct Measure: View {
    let key: String
    let out: ReferenceWritableKeyPath<DevOptions, CGFloat>

    var body: some View {
        WithPerceptionTracking {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { report(proxy.size.height) }
                    .onChange(of: proxy.size.height) { report($0) }
            }
    
        }
    }

    private func report(_ height: CGFloat) {
        guard abs(DevOptions.shared[keyPath: out] - height) > 0.5 else { return }
        DevOptions.shared[keyPath: out] = height
        print("chrome.\(key) h=\(Int(height))")
    }
}

struct TabBar: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var network: NetworkStatus

    var body: some View {
        WithPerceptionTracking {
            HStack(spacing: 0) {
                // Settings is not a tab any more: it opens from the key at the top of each screen.
                ForEach(ShellTab.allCases.filter { $0 != .settings && ($0 != .home || network.isOnline) }) { tab in
                    let selected = app.selectedTab == tab
                    Button(action: {
                        if selected { return }
                        app.selectedTab = tab
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: selected ? tab.symbol : tab.inactiveSymbol)
                                .font(.system(size: 18, weight: .medium))
                            Text(tab.title.uppercased())
                                .font(Theme.micro(9))
                                .letterSpacing(1.2)
                        }
                        .foregroundColor(selected ? Theme.accent : Theme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressShrinkStyle())
                    // The workbench is a long press away from wherever you are, including
                    // from the Library tab — no trip into Settings to reach it.
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                            if tab == .library {
                                DevOptions.shared.workbenchOpen.toggle()
                            }
                        }
                    )
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 4)
            .panel(radius: 20, fill: Theme.panel)
    
        }
    }
}

// MARK: - Dock

/// The now-playing dock: artwork, title in the accent colour, the real format
/// readout, transport keys, and a hairline progress line — the reference
/// layout, sized for 320pt.
struct MiniDock: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            if let track = player.current {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        ArtworkView(image: track.artwork, size: 40, radius: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(Theme.title(14))
                                .foregroundColor(app.coverAccentEnabled ? player.coverAccent : Theme.accent)
                                .lineLimit(1)
                            // Artist — album, as the big player pill writes it, but plain text: the
                            // mini player is a tap-to-open bar, not a set of links.
                            HStack(spacing: 5) {
                                Text(ArtistCredits.names(in: track.artistKey).joined(separator: ", "))
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(Theme.textSecondary)
                                if !track.album.isEmpty {
                                    Text("—")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(Theme.textTertiary)
                                    Text(track.album)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(Theme.textTertiary)
                                }
                            }
                            .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        KeyButton(
                            systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                            size: 36
                        ) {
                            player.togglePlayPause()
                        }
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                        KeyButton(systemImage: "forward.fill", size: 36) {
                            player.next()
                        }
                        .accessibilityLabel("Next")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)

                    ClockProgress(tint: app.coverAccentEnabled ? player.coverAccent : Theme.accent)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                }
                .panel(radius: 16, fill: Theme.panel)
                .contentShape(Rectangle())
                .onTapGesture { app.showPlayer = true }
                .accessibilityHint("Opens the player")
            }
    
        }
    }
}
