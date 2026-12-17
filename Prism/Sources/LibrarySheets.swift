import SwiftUI
import MediaPlayer

struct LibMenuRow: View {
    let icon: String
    let title: String
    let count: Int
    let action: () -> Void
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).foregroundColor(theme.accent).frame(width: 26)
                Text(title).font(.system(size: 19)).foregroundColor(theme.primaryText)
                Spacer()
                Text("\(count)").font(.system(size: 15)).foregroundColor(theme.tertiaryText)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(theme.tertiaryText)
            }.padding(.vertical, 12)
        }
        .accessibilityLabel("\(title), \(count) items")
    }
}

struct LibraryCategorySheet: View {
    let page: LibraryCategory
    @ObservedObject var engine: MusicEngine
    @Environment(\.dismiss) var dismiss
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        // Pushes inside the sheet instead of dismissing and re-presenting:
        // back swipe works, there is no hand-off delay, and the sheet never
        // flickers between "closing" and "opening" states.
        NavigationView {
            ScrollView(showsIndicators: false) {
                Group {
                    if page == .playlists {
                        grid(engine.playlists)
                    } else if page == .albums {
                        grid(engine.albums)
                    } else {
                        songsList
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(theme.background.ignoresSafeArea())
            .navigationTitle(page.rawValue)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                Button("Done") { dismiss() }
                    .font(.headline)
                    .foregroundColor(theme.accent)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func grid(_ groups: [MediaGroup]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(groups) { grp in
                NavigationLink(destination: GroupDetailView(group: grp, engine: engine)) {
                    GroupCardView(group: grp, width: 138)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
    }

    private var songsList: some View {
        LazyVStack(spacing: 0) {
            ForEach(engine.allTracks) { track in
                AppleMusicTrackRow(
                    track: track,
                    isCurrent: engine.currentTrack?.id == track.id,
                    theme: theme
                )
                .onTapGesture {
                    // Play in place and let the mini bar take over — the
                    // sheet stays open (no surprise modal).
                    engine.play(track: track, context: engine.allTracks)
                }
                Divider().background(theme.divider).padding(.leading, 62)
            }
        }
        .padding(.top, 8)
    }
}


struct AppleMusicTrackRow: View {
    let track: TrackItem
    let isCurrent: Bool
    /// The player's queue panel is always dark, so the theme defaults to
    /// dark and library screens pass their own.
    var theme: AppTheme = .current(AppThemeMode.dark.rawValue)

    var body: some View {
        HStack(spacing: 12) {
            ArtView(track: track, size: 50, radius: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.system(size: 16))
                    .foregroundColor(isCurrent ? theme.accent : theme.primaryText).lineLimit(1)
                Text(track.artist).font(.system(size: 13))
                    .foregroundColor(theme.secondaryText).lineLimit(1)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "waveform").font(.system(size: 13, weight: .bold)).foregroundColor(theme.accent)
            } else {
                // Apple Music shows each row's duration on the right.
                Text(Self.durationString(track.duration))
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(theme.tertiaryText)
            }
        }.padding(.vertical, 8).contentShape(Rectangle())
    }

    private static func durationString(_ sec: TimeInterval) -> String {
        String(format: "%d:%02d", Int(sec) / 60, Int(sec) % 60)
    }
}

struct GroupCardView: View {
    let group: MediaGroup
    var width: CGFloat = 150
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        // Donor HomeShelfCard: art corner 12, title 16 semibold a top
        // pad of 10 below the cover, subtitle 15 secondary.
        VStack(alignment: .leading, spacing: 0) {
            ArtView(track: group.artworkTrack, size: width, radius: 12)
            Text(group.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(theme.primaryText)
                .lineLimit(1)
                .padding(.top, 10)
            Text(group.subtitle)
                .font(.system(size: 15))
                .foregroundColor(theme.secondaryText)
                .lineLimit(1)
        }.frame(width: width)
    }
}

/// The album/playlist page. Pushed inside a library sheet, or presented on
/// its own from Home — one view for both, so the two paths behave the same.
struct GroupDetailView: View {
    let group: MediaGroup
    @ObservedObject var engine: MusicEngine
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    private var isPlayingGroup: Bool {
        guard let current = engine.currentTrack else { return false }
        return group.tracks.contains { $0.id == current.id }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                ArtView(track: group.artworkTrack, size: 190, radius: 14)
                    .padding(.top, 8)
                VStack(spacing: 4) {
                    Text(group.title)
                        .font(.title2.bold())
                        .foregroundColor(theme.primaryText)
                        .multilineTextAlignment(.center)
                    Text(group.subtitle)
                        .font(.subheadline)
                        .foregroundColor(theme.secondaryText)
                }
                HStack(spacing: 12) {
                    Button(action: {
                        // Play starts from the top every time; the sheet stays
                        // put and the mini bar reflects it immediately.
                        if let first = group.tracks.first {
                            engine.setShuffle(false)
                            engine.play(track: first, context: group.tracks)
                        }
                    }) {
                        Label("Play", systemImage: "play.fill").font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(theme.controlFill).foregroundColor(theme.accent).cornerRadius(12)
                    }
                    Button(action: {
                        // "Shuffle" turns shuffle *on*, not a toggle.
                        if let first = group.tracks.first {
                            engine.setShuffle(true)
                            engine.play(track: first, context: group.tracks)
                        }
                    }) {
                        Label("Shuffle", systemImage: "shuffle").font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(theme.controlFill).foregroundColor(theme.accent).cornerRadius(12)
                    }
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(group.tracks.enumerated()), id: \.element.id) { index, track in
                        AppleMusicTrackRow(
                            track: track,
                            isCurrent: engine.currentTrack?.id == track.id,
                            theme: theme
                        )
                        .onTapGesture {
                            engine.play(track: track, context: group.tracks)
                        }
                        .contextMenu {
                            Button {
                                engine.play(track: track, context: group.tracks)
                            } label: { Label("Play Now", systemImage: "play.fill") }
                        }
                        Divider().background(theme.divider).padding(.leading, 62)
                    }
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(theme.background.ignoresSafeArea())
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Home's card tap: the group page as a sheet of its own.
struct GroupDetailSheet: View {
    let group: MediaGroup
    @ObservedObject var engine: MusicEngine
    @Environment(\.dismiss) var dismiss
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        NavigationView {
            GroupDetailView(group: group, engine: engine)
                .toolbar {
                    Button("Done") { dismiss() }
                        .font(.headline)
                        .foregroundColor(theme.accent)
                }
        }
        .navigationViewStyle(.stack)
    }
}

struct ArtView: View {
    let track: TrackItem?
    let size: CGFloat
    let radius: CGFloat
    @State private var image: UIImage? = nil
    @State private var loadedID: UInt64? = nil

    init(track: TrackItem?, size: CGFloat, radius: CGFloat) {
        self.track = track
        self.size = size
        self.radius = radius
    }

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                LinearGradient(colors: [.appleMusicRed, Color(red: 0.65, green: 0.1, blue: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: size * 0.36, weight: .bold)).foregroundColor(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // Crossfade when the track under this view changes (player, mini bar).
        .animation(.easeOut(duration: 0.25), value: image)
        .onAppear(perform: load)
        .onChange(of: track?.id) { _ in load() }
        .accessibilityHidden(true)
    }

    private func load() {
        guard let track = track, let item = track.mediaItem, loadedID != track.id else { return }
        loadedID = track.id
        ArtworkCache.shared.image(for: item, id: track.id, pointSize: size) { loaded in
            // Ignore stale responses after a newer track took over.
            guard loadedID == track.id else { return }
            image = loaded
        }
    }
}
