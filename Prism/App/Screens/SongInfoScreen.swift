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
        return found
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 14) {
                        ArtworkView(image: track.artwork, size: 84, radius: 10)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(Theme.title(17))
                                .foregroundColor(Theme.textPrimary)
                                .lineLimit(2)
                            Text(track.artistKey)
                                .font(Theme.body(12))
                                .foregroundColor(Theme.textSecondary)
                                .lineLimit(1)
                            Text(track.albumKey)
                                .font(Theme.micro(10))
                                .foregroundColor(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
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

                    Text("Credits, label and the rest of the record's paperwork come with the catalogue work.")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 6)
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
