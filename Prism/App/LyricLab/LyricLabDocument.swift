import Foundation
import SwiftUI

/// One line while it is being authored: the text, plus an optional timestamp.
/// A `nil` stamp means "not timed yet" — never highlighted, never seeks,
/// exactly like plain lyrics in the real player.
struct EditableLine: Identifiable, Equatable {
    let id = UUID()
    var text: String
    var stamp: TimeInterval?
}

/// Centisecond precision — LRC stamps carry two decimals.
func roundToCentiseconds(_ value: Double) -> Double {
    (value * 100).rounded() / 100
}

/// `[mm:ss.xx]` — the LRC stamp the app's own parser reads back.
func lrcStampTag(_ time: TimeInterval) -> String {
    let t = max(0, time)
    let minutes = Int(t / 60)
    let seconds = t - Double(minutes * 60)
    return String(format: "[%02d:%05.2f]", minutes, seconds)
}

/// The editor's document. Import and export are both exact LRC, and the
/// export is verified by parsing it back with the app's own `LyricParser` —
/// the same parser the real player runs — so anything the lab produces is
/// guaranteed to load in the shipping app.
///
/// Pure model: no UIKit, no player dependency, so it can be compiled into the
/// host-less test bundle later exactly the way `LyricParser` is.
final class LyricLabDocument: ObservableObject {
    @Published private(set) var lines: [EditableLine]
    @Published private(set) var title: String
    @Published private(set) var artist: String

    /// The display shape, an index-aligned pair. `displayLines` is what the
    /// follow panel renders (timed sorted by stamp, untimed after);
    /// `displayRows` is the same lines in the same order carrying the editable
    /// identity. Both are stored, not computed: the transport ticks five
    /// times a second, and computing on read would mint fresh UUIDs per tick
    /// and churn ForEach row identity constantly. One sort, rebuilt on
    /// mutation only, so the two arrays can never disagree about order.
    @Published private(set) var displayLines: [LyricLine]
    @Published private(set) var displayRows: [EditableLine]

    init(lines: [EditableLine] = [], title: String = "", artist: String = "") {
        self.lines = lines
        self.title = title
        self.artist = artist
        let shape = LyricLabDocument.displayShape(lines)
        displayLines = shape.lines
        displayRows = shape.rows
    }

    // MARK: - Import

    /// Builds a document from LRC text (timed) or plain text (untimed).
    /// `[ti:]` / `[ar:]` headers are honoured when present.
    static func fromText(_ raw: String) -> LyricLabDocument {
        let title = headerValue(raw, key: "ti") ?? ""
        let artist = headerValue(raw, key: "ar") ?? ""

        let timed = LyricParser.parseLRC(raw)
        if !timed.isEmpty {
            return LyricLabDocument(
                lines: timed.map { EditableLine(text: $0.text, stamp: $0.time) },
                title: title,
                artist: artist
            )
        }
        let plain = LyricParser.plainLines(raw)
        return LyricLabDocument(
            lines: plain.map { EditableLine(text: $0.text, stamp: nil) },
            title: title,
            artist: artist
        )
    }

    /// The sample verse, pre-stamped.
    static func sample() -> LyricLabDocument {
        fromText(LabFixtures.sampleLyrics)
    }

    /// Replaces the content in place. The document is owned by the lab screen
    /// and observed by several pushed views — swapping the object itself
    /// would split the observation, so imports and the sample reset go
    /// through here instead of constructing a new document.
    func load(_ raw: String) {
        title = Self.headerValue(raw, key: "ti") ?? ""
        artist = Self.headerValue(raw, key: "ar") ?? ""

        let timed = LyricParser.parseLRC(raw)
        if !timed.isEmpty {
            lines = timed.map { EditableLine(text: $0.text, stamp: $0.time) }
        } else {
            lines = LyricParser.plainLines(raw).map { EditableLine(text: $0.text, stamp: nil) }
        }
        rebuildDisplay()
    }

    /// `[ti:Value]` → Value (case-insensitive key, closing bracket required).
    private static func headerValue(_ raw: String, key: String) -> String? {
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.lowercased().hasPrefix("[\(key):") else { continue }
            guard let close = trimmed.firstIndex(of: "]") else { continue }
            let start = trimmed.index(trimmed.startIndex, offsetBy: key.count + 2)
            guard start < close else { continue }
            let value = String(trimmed[start..<close]).trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - Shape

    var stampedCount: Int { lines.filter { $0.stamp != nil }.count }
    var unstampedCount: Int { lines.count - stampedCount }
    var isSynced: Bool { stampedCount > 0 }
    var isEmpty: Bool { lines.isEmpty }

    /// Timed lines sorted by stamp with untimed lines after them — the shape
    /// `LyricsProvider` produces for the real player, from one sort so the
    /// lyric view and the editor render the same order.
    private static func displayShape(_ lines: [EditableLine]) -> (lines: [LyricLine], rows: [EditableLine]) {
        let timed = lines.compactMap { line -> (TimeInterval, EditableLine)? in
            guard let stamp = line.stamp else { return nil }
            return (stamp, line)
        }
        .sorted { $0.0 < $1.0 }

        let untimed = lines.filter { $0.stamp == nil }

        let lyricLines = timed.map { pair -> LyricLine in
            LyricLine(time: pair.0, text: pair.1.text, isTimed: true)
        } + untimed.map { LyricLine(time: 0, text: $0.text, isTimed: false) }

        return (lyricLines, timed.map { $0.1 } + untimed)
    }

    private func rebuildDisplay() {
        let shape = LyricLabDocument.displayShape(lines)
        displayLines = shape.lines
        displayRows = shape.rows
    }

    // MARK: - Editing

    /// Stamps (or re-stamps) a line at the given time, centisecond precision.
    func stamp(lineID: UUID, at time: TimeInterval) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[index].stamp = roundToCentiseconds(max(0, time))
        rebuildDisplay()
    }

    func clearStamp(lineID: UUID) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[index].stamp = nil
        rebuildDisplay()
    }

    func clearAllStamps() {
        for index in lines.indices {
            lines[index].stamp = nil
        }
        rebuildDisplay()
    }

    /// Live text editing from the editor's row fields.
    func setText(lineID: UUID, to text: String) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        guard lines[index].text != text else { return }
        lines[index].text = text
        rebuildDisplay()
    }

    /// Removes a line outright (the editor's context-menu delete).
    func removeLine(lineID: UUID) {
        lines.removeAll { $0.id == lineID }
        rebuildDisplay()
    }

    /// The editor's per-row field binding: the text of one line, live.
    func textBinding(for lineID: UUID) -> Binding<String> {
        Binding(
            get: { self.lines.first(where: { $0.id == lineID })?.text ?? "" },
            set: { self.setText(lineID: lineID, to: $0) }
        )
    }

    /// Interpolates stamps for unstamped lines that sit between two stamped
    /// anchors, in display order — the order the editor shows and the player
    /// will sing. Lines before the first anchor or after the last are left
    /// alone: guessing those would move the error somewhere hidden.
    @discardableResult
    func evenFill() -> Int {
        let ordered = displayRows
        let anchors = ordered.indices.filter { ordered[$0].stamp != nil }
        guard anchors.count >= 2 else { return 0 }
        var filled = 0
        for (a, b) in zip(anchors, anchors.dropFirst()) {
            let count = b - a - 1
            guard count > 0,
                  let start = ordered[a].stamp,
                  let end = ordered[b].stamp,
                  end > start
            else { continue }
            for step in 1...count {
                let fraction = Double(step) / Double(count + 1)
                stamp(lineID: ordered[a + step].id, at: start + (end - start) * fraction)
            }
            filled += count
        }
        return filled
    }

    // MARK: - Export

    /// The export: LRC headers, timed lines in stamp order, then any
    /// unstamped lines as bare text. The parser drops the bare lines on the
    /// read-back, which the round-trip count reflects honestly.
    var lrcText: String {
        var out: [String] = []
        if !title.isEmpty { out.append("[ti:\(title)]") }
        if !artist.isEmpty { out.append("[ar:\(artist)]") }
        out.append("[by:Lyric Lab]")

        let timed = lines.compactMap { line -> (TimeInterval, String)? in
            guard let stamp = line.stamp else { return nil }
            return (stamp, line.text)
        }
        .sorted { $0.0 < $1.0 }

        for (time, text) in timed {
            out.append("\(lrcStampTag(time))\(text)")
        }
        for line in lines where line.stamp == nil {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { out.append(text) }
        }
        return out.joined(separator: "\n")
    }

    /// Parse the export back with the app's own parser. If this disagrees with
    /// `stampedCount`, the export is broken and the UI says so.
    var roundTripCount: Int {
        LyricParser.parseLRC(lrcText).count
    }
}
