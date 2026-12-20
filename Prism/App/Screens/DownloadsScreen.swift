import SwiftUI

/// What is kept offline, and what it costs.
///
/// The keep button has existed since downloads landed and the page behind it never
/// did, which is the same failure as a hidden button: the storage is spent and
/// nothing shows for it. This is that page — a list, a total, a way to get rid of
/// any of it.
struct DownloadsScreen: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var player: LocalPlayer
    @EnvironmentObject private var downloads: DownloadStore

    @State private var confirmRemoveAll = false

    /// One presentation slot for both sheets — the export and a single kept file — because two
    /// `.sheet` modifiers on one view is a documented way to lose one of them.
    private enum Sheet: Identifiable {
        case export
        case share(URL)

        var id: String {
            switch self {
            case .export: return "export"
            case .share(let url): return url.path
            }
        }
    }

    @State private var sheet: Sheet?

    private var totalBytes: Int64 {
        downloads.tracks.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if downloads.tracks.isEmpty {
                    EmptyNote(
                        icon: "arrow.down.circle",
                        title: "Nothing kept offline",
                        message: "Long-press a song in Library and choose Keep Offline, or keep a whole album from its page. Kept files play without a network."
                    )
                } else {
                    summary
                    list
                    removeAll
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Offline")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { kind in
            switch kind {
            case .export:
                ExportSheet()
            case .share(let url):
                ShareSheet(items: [url])
            }
        }
        .alert(isPresented: $confirmRemoveAll) {
            Alert(
                title: Text("Remove all downloads?"),
                message: Text("The files go; your library stays. \(Fmt.bytes(totalBytes)) freed."),
                primaryButton: .destructive(Text("Remove")) {
                    for track in downloads.tracks { downloads.remove(track) }
                },
                secondaryButton: .cancel()
            )
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.bytes(totalBytes))
                    .font(Theme.display(26))
                    .foregroundColor(Theme.textPrimary)
                Text(Fmt.count(downloads.tracks.count, "song"))
                    .font(Theme.micro(10))
                    .tracking(0.8)
                    .foregroundColor(Theme.textTertiary)
                Spacer(minLength: 0)
            }
            if downloads.isBusy {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.7)
                    Text("Keeping \(downloads.done) of \(downloads.total)")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                }
            }
            HStack(spacing: 10) {
                PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                    player.playAll(downloads.tracks)
                }
                PillButton(title: "Shuffle", systemImage: "shuffle") {
                    player.playAll(downloads.tracks, shuffled: true)
                }
            }
            // The one thing this page could not do: get the files out.
            Button {
                sheet = .export
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.up.square")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Export all…")
                        .font(Theme.detail(13))
                    Spacer(minLength: 0)
                    Text(Fmt.bytes(totalBytes))
                        .font(Theme.mono(9))
                        .foregroundColor(Theme.textTertiary)
                }
                .foregroundColor(Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.panelLift)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cornerSmall, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.cornerSmall, style: .continuous)
                        .strokeBorder(Theme.edgeStrong, lineWidth: 1)
                )
            }
            .buttonStyle(PressShrinkStyle())
        }
        .padding(12)
        .panel(radius: Theme.corner)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(downloads.tracks) { track in
                Button {
                    player.play(track, in: downloads.tracks)
                } label: {
                    HStack(spacing: 10) {
                        TrackRow(track: track, isCurrent: player.current?.id == track.id)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        sheet = .share(track.url)
                    } label: {
                        Label("Export this file…", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        downloads.remove(track)
                    } label: {
                        Label("Remove download", systemImage: "trash")
                    }
                }
                Divider().background(Theme.edge).padding(.leading, 58)
            }
        }
    }

    private var removeAll: some View {
        Button {
            confirmRemoveAll = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                Text("Remove all downloads")
                    .font(Theme.detail(12))
            }
            .foregroundColor(Theme.textTertiary)
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}
