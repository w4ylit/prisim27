import SwiftUI

/// The metadata page, base layer.
///
/// The owner asked for the stub and nothing more: the sheet has to exist, be reachable from the
/// player's three dots and from a long press on a song, and show what the app already knows
/// about the file. Credits, composers, label, ISRC and lyric provenance all belong here and will
/// arrive with the catalogue work; drawing a heading for each of them today would be six empty
/// rows pretending to be a feature.
struct SongInfoScreen: View {
    let track: Track
    @Environment(\.presentationMode) private var presentation
    @State private var metadata: TrackMetadata?
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary

    private var rows: [(String, String)] {
        var found: [(String, String)] = []
        found.append(("Duration", Fmt.time(track.duration)))
        found.append(("Format", track.techLine))
        if track.isLossless {
            found.append(("Resolution", "\(Int(track.sampleRate)) Hz · \(track.bitDepth)-bit"))
        }
        found.append(("Size", Fmt.bytes(track.sizeBytes)))
        found.append(("Album", track.albumKey))
        found.append(("Location", track.url.lastPathComponent))
        // The credits and release details YouTube Music publishes for the song, when this track
        // came from there.
        found.append(contentsOf: metadata?.rows ?? [])
        return found
    }

    private var videoID: String? {
        RemoteAutoplay.shared.remote(forTrack: track.id)?.id
    }

    private var performers: [String] {
        ArtistCredits.names(in: track.artistKey)
    }

    /// One line of the details. The album's line opens the album.
    @ViewBuilder
    private func infoRow(_ row: (String, String)) -> some View {
        let line = HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(row.0)
                .font(Theme.body(12))
                .foregroundColor(Theme.textSecondary)
            Spacer(minLength: 8)
            Text(row.1)
                .font(Theme.body(12))
                .foregroundColor(row.0 == "Album" ? Theme.accent : Theme.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        Divider().background(Theme.edge)
        if row.0 == "Album", !track.albumKey.isEmpty {
            Button { openAlbum() } label: { line }
                .buttonStyle(.plain)
        } else {
            line
        }
    }

    /// Opens the artist's page, the same way the player's artist link does.
    private func openArtist(_ name: String) {
        presentation.wrappedValue.dismiss()
        app.openFromPlayer(PageRequest(
            title: name,
            group: library.artists.first { $0.id == name },
            lookup: .artist(name)
        ))
    }

    /// Opens the album from YouTube Music's own link when the song has one, and by name otherwise.
    private func openAlbum() {
        presentation.wrappedValue.dismiss()
        if let linked = RemoteAutoplay.shared.remote(forTrack: track.id)?.albumID {
            app.openFromPlayer(PageRequest(title: track.albumKey, browseID: linked, artworkData: track.artworkData))
            return
        }
        app.openFromPlayer(PageRequest(
            title: track.albumKey,
            group: library.albums.first { $0.id == track.albumKey },
            lookup: .album(artist: ArtistCredits.primary(in: track.artistKey), album: track.albumKey),
            artworkData: track.artworkData
        ))
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .center, spacing: 0) {
                    // The record, centred and large, as the reference's song page draws it.
                    ArtworkView(image: track.artwork, size: 230, radius: 10)
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                        .padding(.top, 18)

                    Text(track.title)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.top, 22)
                        .padding(.horizontal, Theme.gutter)

                    Text([track.artistKey, track.albumKey].joined(separator: " · "))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Theme.textTertiary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.top, 8)
                        .padding(.horizontal, Theme.gutter)

                    VStack(alignment: .leading, spacing: 18) {
                        if !performers.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Performed by")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(Theme.textPrimary)
                                ForEach(performers, id: \.self) { name in
                                    ArtistLinkRow(name: name, fallback: track.artwork) {
                                        openArtist(name)
                                    }
                                }
                            }
                        }

                        VStack(spacing: 0) {
                            ForEach(rows, id: \.0) { row in
                                infoRow(row)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 26)
                }
                .frame(maxWidth: .infinity)
            }
            .task(id: videoID) {
                guard let videoID else { return }
                metadata = await TrackMetadata.load(videoID: videoID)
            }
            .bottomContentInset(.underChrome, breath: 18)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Song info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { presentation.wrappedValue.dismiss() }
                        .font(Theme.detail(13))
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// A performer as a row: a round photo, the name, and a chevron that opens the artist's page.
private struct ArtistLinkRow: View {
    let name: String
    let fallback: UIImage?
    let action: () -> Void
    @State private var photo: URL?

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AsyncImage(url: photo) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ArtworkView(image: fallback, size: 44, radius: 22)
                }
                .frame(width: 44, height: 44)
                .clipShape(Circle())

                Text(name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: name) { photo = await ArtistPhotos.url(for: name) }
    }
}

/// The round photo for an artist, taken from YouTube Music's artist search. Looked up once per
/// name for the life of the app.
enum ArtistPhotos {
    @MainActor private static var known: [String: URL] = [:]

    @MainActor
    static func url(for name: String) async -> URL? {
        if let url = known[name] { return url }
        guard let items = try? await InnerTube.searchItems(name, filter: InnerTube.artistFilter, limit: 5) else {
            return nil
        }
        let wanted = name.lowercased()
        let match = items.first { $0.kind == .artist && $0.title.lowercased() == wanted }
            ?? items.first { $0.kind == .artist }
        guard let url = match?.artworkURL else { return nil }
        known[name] = url
        return url
    }
}
