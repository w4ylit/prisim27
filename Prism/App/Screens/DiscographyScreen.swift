import SwiftUI

/// Which half of an artist's catalogue a page shows.
enum DiscographyKind: String, CaseIterable, Identifiable {
    case albums
    case singles

    var id: String { rawValue }

    var title: String {
        switch self {
        case .albums: return "Albums"
        case .singles: return "Singles & EPs"
        }
    }
}

/// What the discography pages fetched, kept for a few minutes. A page opened again in that time
/// shows its artwork and list at once. Only a successful fetch is kept, so a failure is retried.
@MainActor
enum DiscographyCache {
    private struct Entry {
        let fetched: Date
        let albums: [RemoteAlbum]
    }

    static let lifetime: TimeInterval = 5 * 60
    private static var entries: [String: Entry] = [:]

    static func albums(for key: String) -> [RemoteAlbum]? {
        guard let entry = entries[key],
              Date().timeIntervalSince(entry.fetched) < lifetime
        else { return nil }
        return entry.albums
    }

    static func store(_ albums: [RemoteAlbum], for key: String) {
        entries[key] = Entry(fetched: Date(), albums: albums)
    }
}

/// The whole catalogue of an artist: two buttons at the top, Albums and Singles & EPs, and the
/// records of the one chosen. Each tab asks for its own browse request and shows only its own kind.
struct DiscographyScreen: View {
    let artist: String
    let albumsTarget: BrowseTarget?
    let singlesTarget: BrowseTarget?
    /// What the artist's page already shows. Used when the page offers no full list.
    var known: [RemoteAlbum] = []

    @State private var kind: DiscographyKind
    @State private var items: [DiscographyKind: [RemoteAlbum]] = [:]
    @State private var loading = false
    @State private var failed = false

    init(
        artist: String,
        albumsTarget: BrowseTarget?,
        singlesTarget: BrowseTarget?,
        start: DiscographyKind,
        known: [RemoteAlbum] = []
    ) {
        self.artist = artist
        self.albumsTarget = albumsTarget
        self.singlesTarget = singlesTarget
        self.known = known
        _kind = State(initialValue: start)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    ForEach(DiscographyKind.allCases) { option in
                        tab(option)
                    }
                    Spacer(minLength: 0)
                    // Moves to the other tab: Albums to Singles & EPs, and back.
                    Button {
                        kind = kind == .albums ? .singles : .albums
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(PressShrinkStyle())
                    .accessibilityLabel("Next")
                }
                .padding(.horizontal, Theme.gutter)

                content
            }
            .padding(.top, 12)
            .bottomContentInset()
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(artist)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load(kind) }
        .onChange(of: kind) { load($0) }
    }

    private func tab(_ option: DiscographyKind) -> some View {
        let selected = option == kind
        return Button {
            kind = option
        } label: {
            Text(option.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(selected ? .black : .white)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(selected ? Color.white : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(PressShrinkStyle())
    }

    @ViewBuilder
    private var content: some View {
        if let albums = items[kind], !albums.isEmpty {
            // The same sleeve size as the rails on the artist's page.
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 124), spacing: 16, alignment: .top)],
                alignment: .leading,
                spacing: 20
            ) {
                ForEach(albums) { album in
                    NavigationLink(
                        destination: RemoteDestination(title: album.title, browseID: album.id)
                    ) {
                        VStack(alignment: .leading, spacing: 6) {
                            RemoteArtwork(url: album.artworkURL, size: 124, radius: 8)
                            Text(album.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(1)
                            Text(album.subtitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        .frame(width: 124, alignment: .leading)
                    }
                    .collectionMenu(browseID: album.id, title: album.title)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.gutter)
        } else if loading || (items[kind] == nil && target(for: kind) != nil && !failed) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            Text(failed
                 ? "Couldn't load this. Try again later."
                 : "Nothing here yet.")
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 24)
        }
    }

    private func target(for kind: DiscographyKind) -> BrowseTarget? {
        switch kind {
        case .albums: return albumsTarget
        case .singles: return singlesTarget
        }
    }

    private func load(_ kind: DiscographyKind) {
        guard items[kind] == nil else { return }
        guard let target = target(for: kind) else {
            items[kind] = filter(known, kind)
            return
        }
        let key = target.id + "|" + (target.params ?? "")
        if let cached = DiscographyCache.albums(for: key) {
            items[kind] = filter(cached, kind)
            return
        }
        loading = true
        failed = false
        Task {
            do {
                // The tab says what the page holds, so the page decides the kind of each record.
                let everything = try await YTArtist.allSingles(target, single: kind == .singles)
                DiscographyCache.store(everything, for: key)
                items[kind] = filter(everything, kind)
            } catch {
                failed = true
            }
            loading = false
        }
    }

    private func filter(_ albums: [RemoteAlbum], _ kind: DiscographyKind) -> [RemoteAlbum] {
        albums.filter { kind == .singles ? $0.isSingle : !$0.isSingle }
    }
}
