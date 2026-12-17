import SwiftUI

/// App shell: four native tabs on the donor accent, with every shared
/// host at the root — one library sheet, the full-page player, the mini
/// bar above the tab bar, and the playback alert (template's
/// single-sheet-host rule, kept).
struct ShellView: View {
    @StateObject private var engine = MusicEngine()
    @StateObject private var shell = ShellState()
    @State private var selection: ShellTab = .home

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selection) {
                ForEach(ShellTab.allCases) { tab in
                    screen(for: tab)
                        .tabItem {
                            Text(tab.title)
                            Image(systemName: tab.icon)
                        }
                        .tag(tab)
                }
            }
            .environmentObject(engine)
            .environmentObject(shell)
            // iOS 27 stacked-card feel: the app scales back behind the
            // player (template's window-stack effect).
            .scaleEffect(shell.showPlayer ? 0.92 : 1)
            .clipShape(RoundedRectangle(cornerRadius: shell.showPlayer ? 22 : 0, style: .continuous))
            .animation(.spring(response: 0.3, dampingFraction: 0.95), value: shell.showPlayer)

            // Now-playing bar floats over the native tab bar.
            if engine.currentTrack != nil {
                MiniBar()
                    .environmentObject(engine)
                    .environmentObject(shell)
                    .padding(.bottom, 54)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
        }
        .fullScreenCover(isPresented: $shell.showPlayer) {
            FullNowPlayingView(engine: engine)
        }
        .sheet(item: $shell.librarySheet) { item in
            switch item {
            case .category(let page):
                LibraryCategorySheet(page: page, engine: engine, showPlayer: $shell.showPlayer) { grp in
                    // Dismiss the category sheet first, then present the
                    // group sheet once the dismissal has settled.
                    shell.librarySheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        shell.librarySheet = .group(grp)
                    }
                }
            case .group(let grp):
                GroupDetailSheet(group: grp, engine: engine, showPlayer: $shell.showPlayer)
            }
        }
        .alert("Playback", isPresented: Binding(
            get: { engine.playbackErrorMessage != nil },
            set: { present in if !present { engine.playbackErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(engine.playbackErrorMessage ?? "")
        }
        .accentColor(Theme.accent)
    }

    @ViewBuilder
    private func screen(for tab: ShellTab) -> some View {
        switch tab {
        case .home: HomeScreen()
        case .search: SearchScreen()
        case .library: LibraryScreen()
        case .downloads: DownloadsScreen()
        }
    }
}
