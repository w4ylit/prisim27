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

struct ContentView: View {
    @StateObject private var engine = MusicEngine()
    @Environment(\.openURL) private var openURL
    @State private var tab: PrismTab = .library
    @State private var query = ""
    @State private var showPlayer = false
    @State private var showSettings = false
    @AppStorage(AppearanceSettings.amoledKey) private var amoled = false
    @State private var activePage: LibraryPage?
    @State private var selectedGroup: MediaGroup?

    var filtered: Array<TrackItem> {
        query.isEmpty ? engine.allTracks : engine.allTracks.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.artist.localizedCaseInsensitiveContains(query)
                || $0.albumTitle.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            (amoled ? Color.black : Color(red: 0.04, green: 0.04, blue: 0.06)).ignoresSafeArea()
            if let img = engine.nowPlayingArtwork {
                GeometryReader { g in
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .blur(radius: 85).opacity(0.26).clipped()
                }.ignoresSafeArea()
            }

            // Main content — hosts the library-category sheet.
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tab.rawValue).font(.system(size: 34, weight: .bold)).foregroundColor(.white)
                    Spacer()
                    Button(action: { engine.loadLibrary() }) {
                        Group {
                            if engine.isLoadingLibrary {
                                ProgressView().tint(.appleMusicRed)
                            } else {
                                Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.appleMusicRed)
                            }
                        }
                        .padding(9).background(.ultraThinMaterial).clipShape(Circle())
                    }
                    .accessibilityLabel("Refresh library")
                    .disabled(engine.isLoadingLibrary)
                    Button(action: { showSettings = true }) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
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
                        Image(systemName: "music.note").font(.system(size: 42)).foregroundColor(.appleMusicRed)
                        Text("Allow Apple Music Access").font(.headline).foregroundColor(.white)
                        Text(engine.permissionDenied
                             ? "Prism 27 needs permission to read your Apple Music library. Enable it in Settings to continue."
                             : "Your songs, albums, and playlists are read on-device and never leave your iPhone.")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.65))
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
                            .background(Color.appleMusicRed).foregroundColor(.white).clipShape(Capsule())
                        } else {
                            Button("Connect Library") { engine.requestAuthorization() }
                                .font(.subheadline.bold()).padding(.horizontal, 22).padding(.vertical, 10)
                                .background(Color.appleMusicRed).foregroundColor(.white).clipShape(Capsule())
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tab == .library {
                    if engine.isLoadingLibrary && engine.allTracks.isEmpty {
                        VStack(spacing: 12) {
                            ProgressView().tint(.white)
                            Text("Loading your library…").font(.subheadline).foregroundColor(.white.opacity(0.65))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 20) {
                                VStack(spacing: 0) {
                                    LibMenuRow(icon: "music.note.list", title: "Playlists", count: engine.playlists.count) { activePage = .playlists }
                                    Divider().background(Color.white.opacity(0.14)).padding(.leading, 40)
                                    LibMenuRow(icon: "square.stack.fill", title: "Albums", count: engine.albums.count) { activePage = .albums }
                                    Divider().background(Color.white.opacity(0.14)).padding(.leading, 40)
                                    LibMenuRow(icon: "music.note", title: "Songs", count: engine.allTracks.count) { activePage = .songs }
                                }

                                if engine.allTracks.isEmpty {
                                    VStack(spacing: 10) {
                                        Image(systemName: "music.note.list").font(.system(size: 34)).foregroundColor(.appleMusicRed)
                                        Text("No Songs Found").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                                        Text("Add music to your Apple Music library to see it here.")
                                            .font(.subheadline).foregroundColor(.white.opacity(0.6))
                                            .multilineTextAlignment(.center)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 40)
                                } else if !engine.albums.isEmpty {
                                    // Sheet lives on this inner view (not the
                                    // root) so it never collides with the
                                    // category/player sheets attached below.
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text("Recently Added").font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                                            ForEach(engine.albums) { al in
                                                VStack(alignment: .leading, spacing: 5) {
                                                    ArtView(track: al.artworkTrack, size: 162, radius: 10)
                                                    Text(al.title).font(.system(size: 14, weight: .medium)).foregroundColor(.white).lineLimit(1)
                                                    Text(al.subtitle).font(.system(size: 13)).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                                                }.onTapGesture { selectedGroup = al }
                                            }
                                        }
                                    }
                                    .sheet(item: $selectedGroup) { grp in
                                        GroupDetailSheet(group: grp, engine: engine, showPlayer: $showPlayer)
                                    }
                                }
                            }.padding(.bottom, 150)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(.white.opacity(0.55))
                        TextField("Artists, Albums, and Songs", text: $query).foregroundColor(.white)
                            .accessibilityLabel("Search library")
                    }.padding(11).background(Color.white.opacity(0.1)).cornerRadius(12)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(filtered) { track in
                                AppleMusicTrackRow(track: track, isCurrent: engine.currentTrack?.id == track.id)
                                    .onTapGesture { engine.play(track: track, context: filtered); showPlayer = true }
                                Divider().background(Color.white.opacity(0.12)).padding(.leading, 62)
                            }
                        }.padding(.bottom, 150)
                    }
                }
            }.padding(.horizontal, 16)
            .sheet(item: $activePage) { page in
                LibraryCategorySheet(page: page, engine: engine, showPlayer: $showPlayer)
            }

            // Bottom bar — hosts the now-playing sheet (a different view from
            // the sheets above so multiple sheets can be presented safely).
            VStack(spacing: 10) {
                if let track = engine.currentTrack {
                    HStack(spacing: 11) {
                        ArtView(track: track, size: 40, radius: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).font(.system(size: 14, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                            Text(track.artist).font(.system(size: 12)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(action: { engine.togglePlayPause() }) {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .bold)).foregroundColor(.white).frame(width: 34, height: 34)
                        }
                        .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                        Button(action: { engine.nextTrack() }) {
                            Image(systemName: "forward.fill").font(.system(size: 15, weight: .bold)).foregroundColor(.white).frame(width: 30, height: 34)
                        }
                        .accessibilityLabel("Next track")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7).background(.ultraThinMaterial)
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
                            .foregroundColor(tab == item ? .appleMusicRed : .white.opacity(0.65))
                            .padding(.vertical, 10).padding(.horizontal, 20)
                            .background(tab == item ? Color.white.opacity(0.16) : Color.clear).clipShape(Capsule())
                        }
                    }
                }
                .padding(5).background(.ultraThinMaterial).clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            }.padding(.horizontal, 14).padding(.bottom, 8)
            // Full-page player (not a sheet): its own page with no card
            // edge; the drag handle inside closes it.
            .fullScreenCover(isPresented: $showPlayer) {
                FullNowPlayingView(engine: engine)
            }
        }
        .preferredColorScheme(.dark)
        .alert("Playback", isPresented: Binding(
            get: { engine.playbackErrorMessage != nil },
            set: { present in if !present { engine.playbackErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(engine.playbackErrorMessage ?? "")
        }
    }
}
