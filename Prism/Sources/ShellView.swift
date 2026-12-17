import SwiftUI

/// A close hook the player can call wherever it is hosted: as a sliding card
/// over the shell it has no presentation of its own, so `dismiss` would be a
/// no-op.
private struct ClosePlayerKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var closePlayer: () -> Void {
        get { self[ClosePlayerKey.self] }
        set { self[ClosePlayerKey.self] = newValue }
    }
}

/// App shell: four native tabs, every shared host hung off the root — one
/// library sheet, the playback alert, and the mini bar floating above the
/// tab bar.
///
/// The player is a card that rises over the tabs (BitChord's arrangement)
/// rather than a `fullScreenCover`: a cover cannot be swiped down on iOS 15,
/// and stacking one on top of an open sheet is what left the app looking
/// shrunk with dead buttons.
struct ShellView: View {
    @StateObject private var engine = MusicEngine()
    @StateObject private var shell = ShellState()
    @State private var selection: ShellTab = .home

    private var playerOpen: Bool { shell.showPlayer }

    var body: some View {
        ZStack(alignment: .bottom) {
            tabs
                .scaleEffect(playerOpen ? 0.92 : 1, anchor: .top)
                .clipShape(RoundedRectangle(cornerRadius: playerOpen ? 22 : 0, style: .continuous))
                .animation(.spring(response: 0.34, dampingFraction: 0.92), value: playerOpen)

            if engine.currentTrack != nil && !playerOpen {
                MiniBar()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 52)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if playerOpen {
                FullNowPlayingView(engine: engine)
                    // The card owns its own pull-down (grab band + handle), so
                    // lyric scrolling and the scrubber keep their gestures.
                    .environment(\.closePlayer) { closePlayer() }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .ignoresSafeArea(edges: .bottom)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.9), value: playerOpen)
        .sheet(item: $shell.librarySheet) { item in
            switch item {
            case .category(let page):
                LibraryCategorySheet(page: page, engine: engine)
            case .group(let grp):
                GroupDetailSheet(group: grp, engine: engine)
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
        .environmentObject(engine)
        .environmentObject(shell)
    }

    private var tabs: some View {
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

    private func closePlayer() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.92)) {
            shell.showPlayer = false
        }
    }
}
