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
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Performed by")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(Theme.textPrimary)
                                ForEach(performers, id: \.self) { name in
                                    Text(name)
                                        .font(.system(size: 15, weight: .regular))
                                        .foregroundColor(Theme.textSecondary)
                                }
                            }
                        }

                        VStack(spacing: 0) {
                            ForEach(rows, id: \.0) { row in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(row.0)
                                        .font(Theme.body(12))
                                        .foregroundColor(Theme.textSecondary)
                                    Spacer(minLength: 8)
                                    Text(row.1)
                                        .font(Theme.body(12))
                                        .foregroundColor(Theme.textPrimary)
                                        .multilineTextAlignment(.trailing)
                                        .lineLimit(2)
                                }
                                .padding(.vertical, 9)
                                Divider().background(Theme.edge)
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
