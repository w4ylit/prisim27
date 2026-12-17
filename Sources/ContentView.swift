import SwiftUI
import MediaPlayer
import UIKit

enum PrismTab: String, CaseIterable {
    case library = "Library"
    case search = "Search"
    var icon: String { self == .library ? "music.square.stack.fill" : "magnifyingglass" }
}

enum LibraryPage: String, Identifiable {
    case playlists = "Playlists"
    case albums = "Albums"
    case songs = "Songs"
    var id: String { rawValue }
}

extension Color {
    static let appleMusicRed = Color(red: 0.98, green: 0.18, blue: 0.28)
}

/// Which library sheet the root presents (one at a time). Browse categories
/// and group detail share a single slot — competing sheet hosts in the same
/// hierarchy were causing an open/close loop on album sheets.
private enum LibrarySheetItem: Identifiable {
    case category(LibraryPage)
    case group(MediaGroup)

    var id: String {
        switch self {
        case .category(let page): return "category_\(page.rawValue)"
        case .group(let group): return "group_\(group.id)"
        }
    }
}

struct ContentView: View {
    @StateObject private var engine = MusicEngine()
    @Environment(\.openURL) private var openURL
    @State private var tab: PrismTab = .library
    @State private var query = ""
    @State private var showPlayer = false
    @State private var showSettings = false
    @State private var librarySheet: LibrarySheetItem?

    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false

    private var theme: AppTheme { .current(appThemeRaw, amoled: amoled) }

    var filtered: Array<TrackItem> {
        query.isEmpty ? engine.allTracks : engine.allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.albumTitle.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.background.ignoresSafeArea()

            // Artwork-tinted backdrop only belongs to the dark chrome; the
            // light theme stays clean white (Musyonchez style).
            if theme.mode == .dark, let img = engine.nowPlayingArtwork {
                GeometryReader { g in
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .blur(radius: 85).opacity(0.26).clipped()
                }.ignoresSafeArea()
            }

            // Main content — hosts the library-category sheet.
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tab.rawValue)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(theme.primaryText)
                    Spacer()
                    Button(action: { engine.loadLibrary() }) {
                        Group {
                            if engine.isLoadingLibrary {
                                ProgressView().tint(theme.accent)
                            } else {
                                Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(theme.accent)
                            }
                        }
                        .padding(9).background(.ultraThinMaterial).clipShape(Circle())
                    }
                    .accessibilityLabel("Refresh library")
                    .disabled(engine.isLoadingLibrary)
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .padding(9)
                            .background(.ultraThinMaterial)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Settings")
                    .sheet(isPresented: $showSettings) {
                        SettingsSheet()
                    }
                }.padding(.top, 10)

                if !engine.isAuthorized {
                    VStack(spacing: 14) {
                        Image(systemName: "music.note").font(.system(size: 42)).foregroundColor(theme.accent)
                        Text("Allow Apple Music Access")
                            .font(.headline).foregroundColor(theme.primaryText)
                        Text(engine.permissionDenied
                             ? "Prism 27 needs permission to read your Apple Music library. Enable it in Settings to continue."
                             : "Your songs, albums, and playlists are read on-device and never leave your iPhone.")
                            .font(.subheadline)
                            .foregroundColor(theme.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        if engine.permissionDenied {
                            // A second permission request would return
                            // immediately without prompting, so send the user
                            // to Settings instead of showing a dead button.
                            Button("Open Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                            .font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 10)
                            .background(theme.accent).foregroundColor(.white).clipShape(Capsule())
                        } else {
                            Button("Connect Library") { engine.requestAuthorization() }
                                .font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 10)
                                .background(theme.accent).foregroundColor(.white).clipShape(Capsule())
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tab == .library {
                    if engine.isLoadingLibrary && engine.allTracks.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(theme.accent)
                            Text("Loading your library…")
                                .font(.subheadline).foregroundColor(theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        libraryHome
                    }
                } else {
                    searchTab
                }
            }.padding(.horizontal, 16)
            // Single sheet host for the whole library flow (see
            // LibrarySheetItem) — sequential category → group handoff.
            .sheet(item: $librarySheet) { item in
                switch item {
                case .category(let page):
                    LibraryCategorySheet(page: page, engine: engine, showPlayer: $showPlayer) { grp in
                        // Dismiss the category sheet first, then present the
                        // group sheet once the dismissal has settled.
                        librarySheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            librarySheet = .group(grp)
                        }
                    }
                case .group(let grp):
                    GroupDetailSheet(group: grp, engine: engine, showPlayer: $showPlayer)
                }
            }

            bottomBars
        }
        // iOS 27 stacked-card feel: the app scales back behind the player
        // (AppleMusicStylePlayer's window-stack effect, adapted to SwiftUI).
        .scaleEffect(showPlayer ? 0.92 : 1)
        .clipShape(RoundedRectangle(cornerRadius: showPlayer ? 22 : 0, style: .continuous))
        .animation(.spring(response: 0.3, dampingFraction: 0.95), value: showPlayer)
        .preferredColorScheme(theme.preferredColorScheme)
        .alert("Playback", isPresented: Binding(
            get: { engine.playbackErrorMessage != nil },
            set: { present in if !present { engine.playbackErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(engine.playbackErrorMessage ?? "")
        }
    }

    // MARK: - Library home (Apple Music-style shelves)

    private var libraryHome: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                if engine.allTracks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list").font(.system(size: 34)).foregroundColor(theme.accent)
                        Text("No Songs Found").font(.system(size: 18, weight: .semibold)).foregroundColor(theme.primaryText)
                        Text("Add music to your Apple Music library to see it here.")
                            .font(.subheadline).foregroundColor(theme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                } else {
                    if !engine.albums.isEmpty {
                        LibraryShelf(title: "Recently Added") {
                            ForEach(engine.albums) { al in
                                GroupCardView(group: al, width: 132)
                                    .onTapGesture { librarySheet = .group(al) }
                            }
                        }
                    }
                    if !engine.playlists.isEmpty {
                        LibraryShelf(title: "Playlists") {
                            ForEach(engine.playlists) { pl in
                                GroupCardView(group: pl, width: 132)
                                    .onTapGesture { librarySheet = .group(pl) }
                            }
                        }
                    }

                    // Full lists live behind browse rows.
                    VStack(spacing: 0) {
                        LibMenuRow(icon: "music.note.list", title: "Playlists", count: engine.playlists.count) {
                            librarySheet = .category(.playlists)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "square.stack.fill", title: "Albums", count: engine.albums.count) {
                            librarySheet = .category(.albums)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "music.note", title: "Songs", count: engine.allTracks.count) {
                            librarySheet = .category(.songs)
                        }
                    }
                }
            }.padding(.bottom, 150)
        }
    }

    // MARK: - Search

    private var searchTab: some View {
        VStack(spacing: 14) {
            // iOS 27-style prominent search field with a clear button.
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(theme.secondaryText)
                TextField("Artists, Albums, and Songs", text: $query)
                    .font(.system(size: 16))
                    .foregroundColor(theme.primaryText)
                    .tint(theme.accent)
                    .accessibilityLabel("Search library")
                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundColor(theme.tertiaryText)
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(theme.fieldFill)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            if query.isEmpty {
                // Empty state: browse the library by album — tapping one
                // searches its tracks (Apple Music's browse grid, wired to
                // a local library).
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Browse Your Library")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(theme.primaryText)
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 12),
                                GridItem(.flexible(), spacing: 12),
                            ],
                            spacing: 14
                        ) {
                            ForEach(engine.albums) { album in
                                Button(action: { query = album.title }) {
                                    GroupCardView(group: album, width: 138)
                                }
                                .accessibilityLabel("Search album \(album.title)")
                            }
                        }
                    }
                    .padding(.bottom, 150)
                }
            } else if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 30))
                        .foregroundColor(theme.tertiaryText)
                    Text("No Results")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    Text("No songs match \u{201C}\(query)\u{201D}.")
                        .font(.subheadline)
                        .foregroundColor(theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(filtered) { track in
                            AppleMusicTrackRow(
                                track: track,
                                isCurrent: engine.currentTrack?.id == track.id,
                                theme: theme
                            )
                            .onTapGesture { engine.play(track: track, context: filtered); showPlayer = true }
                            Divider().background(theme.divider).padding(.leading, 62)
                        }
                    }.padding(.bottom, 150)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Mini player bar + tab bar

    private var bottomBars: some View {
        VStack(spacing: 10) {
            if let track = engine.currentTrack {
                VStack(spacing: 0) {
                    HStack(spacing: 11) {
                        ArtView(track: track, size: 40, radius: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            MarqueeText(
                                text: track.title,
                                font: .system(size: 14, weight: .semibold),
                                color: theme.primaryText,
                                height: 18
                            )
                            MarqueeText(
                                text: track.artist,
                                font: .system(size: 12),
                                color: theme.secondaryText,
                                height: 16
                            )
                        }
                        Spacer(minLength: 8)
                        Button(action: { engine.togglePlayPause() }) {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(theme.primaryText).frame(width: 34, height: 34)
                        }
                        .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                        Button(action: { engine.nextTrack() }) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(theme.primaryText).frame(width: 30, height: 34)
                        }
                    .accessibilityLabel("Next track")
                }
                .buttonStyle(PressableIconButtonStyle())
                .padding(.horizontal, 12).padding(.vertical, 7)
                    // Duration bar: playback progress along the bottom edge
                    // of the now-playing bar (elapsed / total track time).
                    miniProgressLine(track: track)
                }
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
                .contentShape(Rectangle())
                .onTapGesture { showPlayer = true }
            }

            HStack(spacing: 8) {
                ForEach(PrismTab.allCases, id: \.self) { item in
                    Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = item } }) {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon).font(.system(size: 16, weight: .semibold))
                            Text(item.rawValue).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(tab == item ? theme.accent : theme.secondaryText)
                        .padding(.vertical, 10).padding(.horizontal, 20)
                        .background(tab == item ? theme.controlFill : Color.clear)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(5).background(.ultraThinMaterial).clipShape(Capsule())
            .overlay(Capsule().stroke(theme.stroke, lineWidth: 0.8))
            .shadow(color: .black.opacity(0.28), radius: 8, y: 4)
        }.padding(.horizontal, 14).padding(.bottom, 8)
        // Full-page player (not a sheet): its own page with no card
        // edge; the drag handle inside closes it.
        .fullScreenCover(isPresented: $showPlayer) {
            FullNowPlayingView(engine: engine)
        }
    }

    /// Thin duration bar pinned to the bottom edge of the now-playing bar:
    /// accent-colored fill = elapsed fraction of the current track.
    private func miniProgressLine(track: TrackItem) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.16)
                theme.accent
                    .frame(width: geo.size.width * miniProgress(track))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func miniProgress(_ track: TrackItem) -> CGFloat {
        guard track.duration > 0 else { return 0 }
        return CGFloat(min(max(engine.currentTime / track.duration, 0), 1))
    }
}

// MARK: - Horizontal shelf (Apple Music-style section)

/// A titled, horizontally scrolling row of cards — the home structure the
/// user picked from Apple Music / Musyonchez. Cards are 132pt so ~2.3 fit
/// on a 4-inch screen, with the next card peeking to signal the scroll.
struct LibraryShelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 21, weight: .bold))
                .foregroundColor(theme.primaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    content
                }
                .padding(.trailing, 8)
            }
        }
    }
}
