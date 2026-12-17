import SwiftUI

/// App shell: four tabs on the donor accent, inline titles (BitChord's
/// navigation style, fitted for the 4-inch screen). Every future screen
/// hangs off this skeleton.
struct ShellView: View {
    @State private var selection: ShellTab = .home

    var body: some View {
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
