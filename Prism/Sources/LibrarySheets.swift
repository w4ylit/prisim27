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
    let page: LibraryPage
    @ObservedObject var engine: MusicEngine
    @Binding var showPlayer: Bool
    /// Handled by the ROOT's single sheet host (LibrarySheetItem): tapping a
    /// card dismisses this sheet and presents the group detail next.
    let onSelectGroup: (MediaGroup) -> Void
    @Environment(\.dismiss) var dismiss
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(page.rawValue)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(theme.primaryText)
                    Spacer()
                    Button("Done") { dismiss() }.font(.headline).foregroundColor(theme.accent)
                }.padding(.top, 14)

                ScrollView(showsIndicators: false) {
                    if page == .playlists {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                            ForEach(engine.playlists) { pl in
                                // The group sheet is presented from this
                                // sheet's own state — no dismissal + delayed
                                // re-presentation race.
                                GroupCardView(group: pl).onTapGesture { onSelectGroup(pl) }
                            }
                        }
                    } else if page == .albums {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                            ForEach(engine.albums) { al in
                                GroupCardView(group: al).onTapGesture { onSelectGroup(al) }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(engine.allTracks) { track in
                                AppleMusicTrackRow(
                                    track: track,
                                    isCurrent: engine.currentTrack?.id == track.id,
                                    theme: theme
                                )
                                .onTapGesture {
                                    engine.play(track: track, context: engine.allTracks)
                                    showPlayer = true
                                }
                                Divider().background(theme.divider).padding(.leading, 62)
                            }
                        }.padding(.bottom, 150)
                    }
                }
            }.padding(.horizontal, 16)
        }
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

struct GroupDetailSheet: View {
    let group: MediaGroup
    @ObservedObject var engine: MusicEngine
    @Binding var showPlayer: Bool
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    Capsule().fill(theme.tertiaryText).frame(width: 38, height: 5).padding(.top, 10)
                    ArtView(track: group.artworkTrack, size: 190, radius: 14)
                    Text(group.title).font(.title2.bold()).foregroundColor(theme.primaryText)
                        .multilineTextAlignment(.center)
                    Text(group.subtitle).font(.subheadline).foregroundColor(theme.secondaryText)
                    HStack(spacing: 12) {
                        Button(action: {
                            // Keep this sheet open: the player is presented on
                            // top (no dismiss + immediate re-present race).
                            if let f = group.tracks.first {
                                engine.play(track: f, context: group.tracks)
                                showPlayer = true
                            }
                        }) {
                            Label("Play", systemImage: "play.fill").font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(.vertical, 11)
                                .background(theme.controlFill).foregroundColor(theme.accent).cornerRadius(12)
                        }
                        Button(action: {
                            // "Shuffle" must turn shuffle *on*, not toggle it.
                            if let f = group.tracks.first {
                                engine.setShuffle(true)
                                engine.play(track: f, context: group.tracks)
                                showPlayer = true
                            }
                        }) {
                            Label("Shuffle", systemImage: "shuffle").font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(.vertical, 11)
                                .background(theme.controlFill).foregroundColor(theme.accent).cornerRadius(12)
                        }
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(group.tracks) { track in
                            AppleMusicTrackRow(
                                track: track,
                                isCurrent: engine.currentTrack?.id == track.id,
                                theme: theme
                            )
                            .onTapGesture {
                                engine.play(track: track, context: group.tracks)
                                showPlayer = true
                            }
                            Divider().background(theme.divider).padding(.leading, 62)
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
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
