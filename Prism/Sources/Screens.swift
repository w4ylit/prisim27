import SwiftUI

// Shell placeholders — the skeleton every donor screen fills in next
// (skill: shell first, then BitChord screens fitted to 320×568).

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

struct HomeScreen: View {
    var body: some View {
        NavigationView {
            ScrollView {
                ScreenPlaceholder(
                    icon: "square.grid.2x2",
                    title: "Home",
                    message: "Library shelves land here — the donor's browse shelves, fitted to the 4-inch screen."
                )
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct SearchScreen: View {
    var body: some View {
        NavigationView {
            VStack(spacing: 14) {
                // The donor search field's shape, static until the
                // library connection lands.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(Theme.secondary)
                    Text("Artists, Albums, and Songs")
                        .font(.system(size: 16))
                        .foregroundColor(Theme.tertiary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(Theme.fieldFill)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                ScreenPlaceholder(
                    icon: "music.note",
                    title: "Search",
                    message: "Filter pills, top result and sectioned results arrive with the donor search screen."
                )

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct LibraryScreen: View {
    var body: some View {
        NavigationView {
            ScrollView {
                ScreenPlaceholder(
                    icon: "square.stack",
                    title: "Library",
                    message: "Playlists, albums and songs — connects to the offline player next."
                )
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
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
