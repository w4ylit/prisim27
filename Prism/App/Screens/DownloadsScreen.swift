import SwiftUI
import Perception

/// What is kept offline, and what it costs.
///
/// The keep button has existed since downloads landed and the page behind it never
/// did, which is the same failure as a hidden button: the storage is spent and
/// nothing shows for it. This is that page — a list, a total, a way to get rid of
/// any of it.
struct DownloadsScreen: View {
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var downloads: DownloadStore

    @State private var confirmRemoveAll = false

    /// The export is the only sheet here. Its songs come from the page: the selection, or the
    /// one song a person long-pressed. A export of the whole list is not offered.
    private enum Sheet: Identifiable {
        case export([Track])

        var id: String { "export" }
    }

    @State private var sheet: Sheet?
    /// Select mode: tapping a song picks it instead of playing it, and the export takes the picks.
    @State private var selecting = false
    @State private var picked: Set<String> = []

    /// "Keeping Title · 3 of 12", or the count alone between songs.
    private var activeLine: String {
        if let title = downloads.currentTitle {
            let position = min(downloads.done + 1, max(downloads.total, 1))
            return "Keeping \(title) · \(position) of \(downloads.total)"
        }
        return "Keeping \(downloads.done) of \(downloads.total)"
    }

    private var totalBytes: Int64 {
        downloads.tracks.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    var body: some View {
        WithPerceptionTracking {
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
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Offline")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $sheet) { kind in
                switch kind {
                case .export(let tracks):
                    ExportSheet(tracks: tracks)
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
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.bytes(totalBytes))
                    .font(Theme.display(26))
                    .foregroundColor(Theme.textPrimary)
                Text(Fmt.count(downloads.tracks.count, "song"))
                    .font(Theme.micro(10))
                    .letterSpacing(0.8)
                    .foregroundColor(Theme.textTertiary)
                Spacer(minLength: 0)
            }
            if downloads.isBusy {
                // The active row: the song being kept, and how far through the set it is.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.7)
                        Text(activeLine)
                            .font(Theme.micro(10))
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    ProgressView(value: Double(downloads.done), total: Double(max(downloads.total, 1)))
                        .tint(Theme.accent)
                }
                .padding(12)
                .panel(radius: Theme.corner)
            }
            HStack(spacing: 10) {
                PillButton(title: "Play", systemImage: "play.fill", prominent: true) {
                    player.playAll(downloads.tracks)
                }
                PillButton(title: "Shuffle", systemImage: "shuffle") {
                    player.playAll(downloads.tracks, shuffled: true)
                }
            }
            HStack(spacing: 10) {
                if selecting {
                    PillButton(title: "Cancel", systemImage: "xmark") {
                        selecting = false
                        picked.removeAll()
                    }
                    PillButton(title: "Export \(picked.count)", systemImage: "arrow.up.square", prominent: true) {
                        sheet = .export(downloads.tracks.filter { picked.contains($0.id) })
                    }
                    .disabled(picked.isEmpty)
                    .opacity(picked.isEmpty ? 0.5 : 1)
                } else {
                    PillButton(title: "Select", systemImage: "checkmark.circle") {
                        selecting = true
                    }
                }
            }
        }
        .padding(12)
        .panel(radius: Theme.corner)
    }

    private var list: some View {
        ListStack(spacing: 0) {
            ForEach(downloads.tracks) { track in
                Button {
                    if selecting {
                        if picked.contains(track.id) { picked.remove(track.id) } else { picked.insert(track.id) }
                    } else {
                        player.play(track, in: downloads.tracks)
                    }
                } label: {
                    HStack(spacing: 10) {
                        if selecting {
                            Image(systemName: picked.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18))
                                .foregroundColor(picked.contains(track.id) ? Theme.accent : Theme.textTertiary)
                        }
                        TrackRow(track: track, isCurrent: player.current?.id == track.id)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu {
                    TrackMenuItems(track: track)
                    Divider()
                    Button {
                        sheet = .export([track])
                    } label: {
                        Label("Export this song…", systemImage: "square.and.arrow.up")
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
