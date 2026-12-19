import SwiftUI

/// The lab's root: owns the document and the silent transport, links to the
/// three surfaces (player, synced lyrics, stamp editor), and reads the
/// document state honestly — including the round-trip count through the
/// app's own parser. Reached from Settings.
struct LyricLabHome: View {
    @StateObject private var document = LyricLabDocument.sample()
    @StateObject private var player = LabPlayer()

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                stats

                SectionLabel(text: "Screens")
                VStack(spacing: 0) {
                    screenLink(
                        icon: "play.circle",
                        title: "Player",
                        subtitle: "Full player UI on the silent transport",
                        destination: LabPlayerScreen(player: player, document: document)
                    )
                    Divider().background(Theme.edge)
                    screenLink(
                        icon: "quote.bubble",
                        title: "Lyrics",
                        subtitle: "Synced display — follow, browse, tap-to-seek",
                        destination: LabLyricsView(player: player, document: document)
                    )
                    Divider().background(Theme.edge)
                    screenLink(
                        icon: "square.and.pencil",
                        title: "Stamp Editor",
                        subtitle: "Tap-to-stamp LRC authoring",
                        destination: LabStampEditor(player: player, document: document)
                    )
                }
                .panel(radius: Theme.corner)

                SectionLabel(text: "Notes")
                Text(notes)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Lyric Lab")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Document stats

    private var stats: some View {
        StatCard(title: "Document") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 0) {
                    statColumn("Lines", "\(document.lines.count)")
                    statColumn("Stamped", "\(document.stampedCount)")
                    statColumn("Reads Back", "\(document.roundTripCount)/\(document.stampedCount)")
                }
                Text(
                    "\(document.title.isEmpty ? "Untitled" : document.title) · \(document.artist.isEmpty ? "no artist" : document.artist)"
                )
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
            }
        }
    }

    private func statColumn(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.title(17))
                .foregroundColor(Theme.textPrimary)
                .monospacedDigit()
            Text(label.uppercased())
                .font(Theme.micro(9))
                .tracking(1.1)
                .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Links

    private func screenLink<D: View>(
        icon: String,
        title: String,
        subtitle: String,
        destination: D
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var notes: String {
        "Lab fixtures stand in for tracks and the transport is a silent 0.2 s clock — no audio engine runs here, so the player UI and lyric timing can be exercised on a real device. "
        + "Stamps land at centisecond precision; the rate dial (1×, ½×, ¼×) makes hand-stamping precise. "
        + "Export is exact LRC, verified by reading it back through the app's own LyricParser. "
        + "Everything is built on the app's tokens (Theme, Components, Fmt) and the app's lyric model, so these surfaces can fold into the main app unchanged."
    }
}
