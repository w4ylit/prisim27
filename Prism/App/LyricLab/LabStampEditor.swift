import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The tap-to-stamp LRC editor: a transport strip (play/pause, ±10 s, a
/// hairline scrubber, the 1×/½×/¼× rate dial), the stamp key that writes the
/// playhead time onto the cursor line and advances, and the line list —
/// a text field per line, tap a time chip to seek and move the cursor,
/// long-press for nudges, re-stamps and deletions.
///
/// Stamps land at centisecond precision; the export is exact LRC verified by
/// reading it back through the app's own `LyricParser`
/// (`LyricLabDocument.lrcText` / `roundTripCount`).
struct LabStampEditor: View {
    @ObservedObject var player: LabPlayer
    @ObservedObject var document: LyricLabDocument

    /// The line the next stamp lands on; nil once every line is stamped.
    @State private var cursorID: UUID?
    @State private var showFilePicker = false
    @State private var showShare = false
    @State private var shareURL: URL?
    @State private var status: String?

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel(text: "Transport")
                transportStrip

                stampKey

                SectionLabel(text: "Lines")
                lineList

                SectionLabel(text: "Document")
                actionBar
                statusFooter
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Stamp Editor")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if cursorID == nil { cursorID = document.displayRows.first?.id }
        }
        .sheet(isPresented: $showFilePicker) {
            LrcFilePicker { text in
                showFilePicker = false
                if let text {
                    document.load(text)
                    cursorID = document.displayRows.first?.id
                    status = "Imported \(document.lines.count) lines from file"
                } else {
                    status = "Could not read that file"
                }
            }
        }
        .sheet(isPresented: $showShare) {
            if let url = shareURL {
                LabShareSheet(items: [url])
            } else {
                LabShareSheet(items: [document.lrcText as NSString])
            }
        }
    }

    // MARK: - Stamp key

    /// The line the next stamp lands on.
    private var nextLine: EditableLine? {
        guard let id = cursorID else { return nil }
        return document.displayRows.first(where: { $0.id == id })
    }

    private var stampKey: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let line = nextLine {
                PillButton(
                    title: "STAMP  \(stampText(player.currentTime))  →  \"\(shortened(line.text))\"",
                    systemImage: "waveform",
                    prominent: true
                ) { stampNext() }
                Text("Falls on the highlighted line; the cursor advances on each stamp.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
            } else if !document.displayRows.isEmpty {
                PillButton(
                    title: "All lines stamped",
                    systemImage: "checkmark.circle",
                    prominent: false
                ) { stampNext() }
                Text("Tap a line's time chip to move the stamp cursor back.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
            } else {
                PillButton(
                    title: "Import lyrics to begin",
                    systemImage: "doc.on.doc",
                    prominent: false
                ) { showFilePicker = true }
                Text("Paste or import a .lrc (or plain verse), then stamp it against the transport.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
            }
        }
    }

    private func stampNext() {
        guard let line = nextLine else { return }
        let time = player.currentTime
        document.stamp(lineID: line.id, at: time)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        status = "Stamped \(stampText(time)) — \"\(shortened(line.text))\""
        if let index = document.displayRows.firstIndex(where: { $0.id == line.id }) {
            cursorID = index + 1 < document.displayRows.count
                ? document.displayRows[index + 1].id
                : nil
        }
    }

    // MARK: - Transport

    private var transportStrip: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                KeyButton(systemImage: "gobackward.10", size: 36) {
                    player.seek(to: player.currentTime - 10)
                }
                .frame(maxWidth: .infinity)

                KeyButton(
                    systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                    size: 48,
                    filled: true
                ) { player.togglePlayPause() }
                .frame(maxWidth: .infinity)

                KeyButton(systemImage: "goforward.10", size: 36) {
                    player.seek(to: player.currentTime + 10)
                }
                .frame(maxWidth: .infinity)

                rateKey
                    .frame(maxWidth: .infinity)
            }

            miniScrubber
        }
        .padding(12)
        .panel(radius: Theme.corner)
    }

    /// The rate dial on a key: 1× → ½× → ¼× → 1×. Slow rates make
    /// hand-stamping placeable to the tenth of a second.
    private var rateKey: some View {
        Button(action: { player.cycleRate() }) {
            Text(player.rateLabel)
                .font(Theme.mono(13))
                .foregroundColor(player.rate != 1 ? Theme.accent : Theme.textSecondary)
                .frame(width: 36, height: 36)
                .background(Theme.panelLift)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Theme.edgeStrong, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressShrinkStyle())
    }

    private var miniScrubber: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.2)).frame(height: 2)
                    Capsule().fill(Theme.textPrimary)
                        .frame(width: max(0, width * player.progress), height: 2)
                    Circle()
                        .fill(Theme.textPrimary)
                        .frame(width: 8, height: 8)
                        .offset(x: max(0, width * player.progress) - 4)
                }
                .frame(height: 14)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            let fraction = min(max(0, Double(value.location.x / width)), 1)
                            player.seek(to: fraction * player.duration)
                        }
                )
            }
            .frame(height: 14)

            HStack {
                Text(Fmt.time(player.currentTime))
                Spacer()
                Text("-" + Fmt.time(max(0, player.duration - player.currentTime)))
            }
            .font(Theme.mono(9))
            .foregroundColor(Theme.textTertiary)
        }
    }

    // MARK: - Line list

    private var lineList: some View {
        LazyVStack(spacing: 0) {
            ForEach(document.displayRows) { line in
                editorRow(line)
                if line.id != document.displayRows.last?.id {
                    Divider().background(Theme.edge)
                }
            }
        }
        .panel(radius: Theme.corner)
    }

    private func editorRow(_ line: EditableLine) -> some View {
        let isCursor = line.id == cursorID
        return HStack(spacing: 10) {
            Button(action: {
                cursorID = line.id
                if let stamp = line.stamp { player.seek(to: stamp) }
            }) {
                Text(line.stamp.map { stampText($0) } ?? "-:--")
                    .font(Theme.mono(11))
                    .foregroundColor(
                        line.stamp == nil ? Theme.textTertiary
                        : (isCursor ? Theme.accent : Theme.textSecondary)
                    )
                    .frame(width: 58, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            TextField("Line", text: document.textBinding(for: line.id))
                .font(Theme.body(15))
                .foregroundColor(isCursor ? Theme.textPrimary : Theme.textSecondary)

            if isCursor {
                Circle().fill(Theme.accent).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isCursor ? Theme.accent.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { cursorID = line.id }
        .contextMenu {
            Button {
                document.stamp(lineID: line.id, at: player.currentTime)
                status = "Stamped \(stampText(player.currentTime)) — \"\(shortened(line.text))\""
            } label: {
                Label("Stamp at playhead", systemImage: "waveform")
            }
            Button {
                cursorID = line.id
                if let stamp = line.stamp { player.seek(to: stamp) }
            } label: {
                Label("Seek here", systemImage: "arrow.right.circle")
            }
            if line.stamp != nil {
                Button {
                    document.clearStamp(lineID: line.id)
                    status = "Cleared a stamp"
                } label: {
                    Label("Clear stamp", systemImage: "xmark.circle")
                }
                Button { nudge(line, by: -0.1) } label: {
                    Label("Nudge -0.1 s", systemImage: "minus.circle")
                }
                Button { nudge(line, by: 0.1) } label: {
                    Label("Nudge +0.1 s", systemImage: "plus.circle")
                }
            }
            Button(role: .destructive) {
                document.removeLine(lineID: line.id)
                status = "Removed a line"
            } label: {
                Label("Delete line", systemImage: "trash")
            }
        }
    }

    private func nudge(_ line: EditableLine, by delta: TimeInterval) {
        guard let stamp = line.stamp else { return }
        document.stamp(lineID: line.id, at: max(0, stamp + delta))
        status = delta > 0 ? "Nudged +0.1 s" : "Nudged -0.1 s"
    }

    // MARK: - Document actions

    private var actionBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                PillButton(title: "Import .lrc", systemImage: "doc.on.doc") { showFilePicker = true }
                PillButton(title: "Paste", systemImage: "doc.on.clipboard") { paste() }
            }
            HStack(spacing: 8) {
                PillButton(title: "Fill Even", systemImage: "wand.and.stars") { fillEven() }
                PillButton(title: "Clear Stamps", systemImage: "xmark.circle") {
                    document.clearAllStamps()
                    status = "Cleared all stamps"
                }
            }
            HStack(spacing: 8) {
                PillButton(title: "Copy LRC", systemImage: "doc.on.doc") { copyLRC() }
                PillButton(title: "Share .lrc", systemImage: "tray.and.arrow.up", prominent: true) { shareLRC() }
            }
        }
    }

    private func fillEven() {
        let filled = document.evenFill()
        status = filled > 0
            ? "Interpolated \(filled) stamps between anchors"
            : "Needs two stamped anchors first"
    }

    private func paste() {
        guard let raw = UIPasteboard.general.string, !raw.isEmpty else {
            status = "Clipboard is empty"
            return
        }
        document.load(raw)
        cursorID = document.displayRows.first?.id
        status = "Pasted \(document.lines.count) lines"
    }

    private func copyLRC() {
        UIPasteboard.general.string = document.lrcText
        status = "LRC copied to the clipboard"
    }

    /// Exports as a real `<Title>.lrc` file to the temp folder and hands that
    /// to the share sheet, falling back to raw text if the write fails.
    private func shareLRC() {
        let base = document.title.isEmpty ? "Lyric Lab" : document.title
        let safe = base.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safe).lrc")
        do {
            try document.lrcText.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
        } catch {
            shareURL = nil
        }
        showShare = true
    }

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let status = status {
                Text(status)
                    .font(Theme.mono(10))
                    .foregroundColor(Theme.textSecondary)
            }
            Text(
                "\(document.stampedCount) stamped · \(document.unstampedCount) plain · export reads \(document.roundTripCount) back"
            )
            .font(Theme.mono(10))
            .foregroundColor(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 1:23.45 — the same shape the LRC tag carries, for chips and statuses.
    private func stampText(_ t: TimeInterval) -> String {
        let minutes = Int(t) / 60
        let seconds = t - Double(minutes * 60)
        return String(format: "%d:%05.2f", minutes, seconds)
    }

    private func shortened(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > 28 {
            return String(trimmed.prefix(26)) + "…"
        }
        return trimmed.isEmpty ? "(empty)" : trimmed
    }
}

// MARK: - System pickers

/// The system file picker scoped to text — the same recipe as `FileImporter`
/// (coordinator, copy-on-open) but for `.lrc`/text content instead of audio.
/// `.data` is included deliberately: a `.lrc` file often carries no declared
/// UTI, and without a permissive type the picker would grey it out.
struct LrcFilePicker: UIViewControllerRepresentable {
    let onPick: (String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types: [UTType] = [
            UTType(filenameExtension: "lrc"),
            .text,
            .plainText,
            .data,
        ].compactMap { $0 }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (String?) -> Void

        init(onPick: @escaping (String?) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            guard let url = urls.first else {
                onPick(nil)
                return
            }
            // UTF-8 first, then a lossy Latin-1 pass for old .lrc files.
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                onPick(text)
            } else if let text = try? String(contentsOf: url, encoding: .isoLatin1) {
                onPick(text)
            } else {
                onPick(nil)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick(nil)
        }
    }
}

/// The iOS 15-era share sheet (ShareLink is iOS 16 and off-limits here).
struct LabShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
