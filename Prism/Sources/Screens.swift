import SwiftUI

// The library-facing screens, salvaged from the template and reworked
// onto the shell: Home carries the shelves, Library the browse rows,
// Downloads waits for its feature (donor screens fitted to ogSE).

/// Shared empty-state block: donor typography, centered.
struct ScreenPlaceholder: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundColor(Theme.accent)
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(Theme.primary)
            Text(message)
                .font(.system(size: 15))
                .foregroundColor(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 32)
    }
}

/// Donor BrowseSectionHeader over a sideways row of cards (template's
/// LibraryShelf, donor typography).
private struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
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

struct HomeScreen: View {
    @EnvironmentObject private var engine: MusicEngine
    @EnvironmentObject private var shell: ShellState
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    if engine.allTracks.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 34))
                                .foregroundColor(theme.accent)
                            Text("No Songs Found")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            Text("Add music to your Apple Music library to see it here.")
                                .font(.subheadline)
                                .foregroundColor(theme.secondaryText)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        if !engine.albums.isEmpty {
                            Shelf(title: "Recently Added") {
                                ForEach(engine.albums) { album in
                                    GroupCardView(group: album, width: 132)
                                        .onTapGesture { shell.librarySheet = .group(album) }
                                }
                            }
                        }
                        if !engine.playlists.isEmpty {
                            Shelf(title: "Playlists") {
                                ForEach(engine.playlists) { playlist in
                                    GroupCardView(group: playlist, width: 132)
                                        .onTapGesture { shell.librarySheet = .group(playlist) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 150)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct LibraryScreen: View {
    @EnvironmentObject private var engine: MusicEngine
    @EnvironmentObject private var shell: ShellState
    @State private var showSettings = false
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue

    private var theme: AppTheme { .current(appThemeRaw) }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if engine.allTracks.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 34))
                                .foregroundColor(theme.accent)
                            Text("No Songs Found")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(theme.primaryText)
                            Text("Add music to your Apple Music library to see it here.")
                                .font(.subheadline)
                                .foregroundColor(theme.secondaryText)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                    } else {
                        // Full lists live behind browse rows (template).
                        LibMenuRow(icon: "music.note.list", title: "Playlists", count: engine.playlists.count) {
                            shell.librarySheet = .category(.playlists)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "square.stack.fill", title: "Albums", count: engine.albums.count) {
                            shell.librarySheet = .category(.albums)
                        }
                        Divider().background(theme.divider).padding(.leading, 40)
                        LibMenuRow(icon: "music.note", title: "Songs", count: engine.allTracks.count) {
                            shell.librarySheet = .category(.songs)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 150)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape")
                        .foregroundColor(theme.primaryText)
                }
                .accessibilityLabel("Settings")
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet()
            }
        }
    }
}

struct DownloadsScreen: View {
    var body: some View {
        NavigationView {
            ScrollView {
                ScreenPlaceholder(
                    icon: "arrow.down.circle",
                    title: "No downloads yet",
                    message: "Downloads and cache management live here."
                )
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
