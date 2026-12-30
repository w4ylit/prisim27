import SwiftUI
import UIKit

/// The export screen.
///
/// It answers the three questions an export has to answer before it runs — what is going out,
/// how it should be arranged, and where it goes — and then hands the finished folder to the
/// system share sheet, which is where "Files", AirDrop and everything else already live. The
/// app does not need its own file browser to export a library.
struct ExportSheet: View {
    /// What goes out: the songs the page was opened with, never the whole downloads list.
    let tracks: [Track]

    @ObservedObject private var export = ExportStore.shared

    /// The arrangement, remembered: an export is usually the same export twice.
    @AppStorage("prism.export.folders") private var folders = true
    @AppStorage("prism.export.playlist") private var playlist = true
    @AppStorage("prism.export.artwork") private var artwork = true

    @State private var showingShare = false
    @Environment(\.presentationMode) private var presentation

    private var totalBytes: Int64 {
        tracks.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            summary

            options

            Spacer(minLength: 0)

            footer
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 18)
        .bottomContentInset(breath: 20)
        .background(Theme.background.ignoresSafeArea())
        .onDisappear { export.discard() }
        .sheet(isPresented: $showingShare) {
            if let folder = export.folder {
                ShareSheet(items: [folder])
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Export")
                .font(Theme.display(24))
                .foregroundColor(Theme.textPrimary)
            Spacer(minLength: 0)
            Button("Close") { presentation.wrappedValue.dismiss() }
                .font(Theme.detail(13))
                .foregroundColor(Theme.textSecondary)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(Fmt.count(tracks.count, "song")) going out")
                .font(Theme.body(13))
                .foregroundColor(Theme.textPrimary)
            Text("\(Fmt.bytes(totalBytes)) of audio, its lyrics where they were found, and the sleeves — copied into a folder with the names a person expects, then handed to Files or AirDrop.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .panel(radius: Theme.corner)
    }

    private var options: some View {
        VStack(spacing: 0) {
            toggle("Artist and album folders", "Artist/Album/Title.m4a", $folders)
            Divider().background(Theme.edge)
            toggle("Playlist file", "One .m3u8 in order, readable by any player", $playlist)
            Divider().background(Theme.edge)
            toggle("Album covers", "One cover.jpg per record, beside its tracks", $artwork)
        }
        .padding(.horizontal, 12)
        .panel(radius: Theme.corner)
    }

    private func toggle(_ title: String, _ detail: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                Text(detail)
                    .font(Theme.micro(9))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .failed(let message) = export.stage {
                Text(message)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if export.isStaging {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.75)
                    Text("Copying \(export.done) of \(export.total)…")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textSecondary)
                }
            }

            if export.stage == .ready {
                Text("\(Fmt.bytes(export.bytes)) ready · \(export.total) files")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)

                PillButton(title: "Share folder", systemImage: "square.and.arrow.up", prominent: true) {
                    showingShare = true
                }
                Button("Done") { presentation.wrappedValue.dismiss() }
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            } else if !export.isStaging {
                PillButton(title: "Prepare export", systemImage: "arrow.up.square", prominent: true) {
                    Task {
                        await export.prepare(
                            tracks,
                            folders: folders,
                            playlist: playlist,
                            includeArtwork: artwork
                        )
                    }
                }
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.5 : 1)
            }
        }
    }
}

/// The system share sheet. One view controller, no wrapper of our own: the sheet already knows
/// how to save to Files, AirDrop a folder, and everything else a phone can do with one.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
