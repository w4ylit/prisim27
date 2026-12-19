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

    init(lines: [EditableLine] = [], title: String = "", artist: String = "") {
        self.lines = lines
        self.title = title
        self.artist = artist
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

    /// The lines the display renders: timed lines sorted by time, untimed
    /// lines kept after them — the same shape `LyricsProvider` produces, so
    /// the lab's display view is interchangeable with the real panel's input.
    var displayLines: [LyricLine] {
        let timed = lines.compactMap { line -> LyricLine? in
            guard let stamp = line.stamp else { return nil }
            return LyricLine(time: stamp, text: line.text, isTimed: true)
        }
        .sorted { $0.time < $1.time }

        let untimed = lines.filter { $0.stamp == nil }
            .map { LyricLine(time: 0, text: $0.text, isTimed: false) }

        return timed + untimed
    }

    // MARK: - Editing

    /// Stamps (or re-stamps) a line at the given time, centisecond precision.
    func stamp(lineID: UUID, at time: TimeInterval) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[index].stamp = roundToCentiseconds(max(0, time))
    }

    func clearStamp(lineID: UUID) {
        guard let index = lines.firstIndex(where: { $0.id == lineID }) else { return }
        lines[index].stamp = nil
    }

    func clearAllStamps() {
        for index in lines.indices {
            lines[index].stamp = nil
        }
    }

    /// Interpolates stamps for unstamped lines that sit between two stamped
    /// anchors. Lines before the first anchor or after the last are left
    /// alone: guessing those would move the error somewhere hidden.
    @discardableResult
    func evenFill() -> Int {
        let anchors = lines.indices.filter { lines[$0].stamp != nil }
        guard anchors.count >= 2 else { return 0 }
        var filled = 0
        for (a, b) in zip(anchors, anchors.dropFirst()) {
            let count = b - a - 1
            guard count > 0,
                  let start = lines[a].stamp,
                  let end = lines[b].stamp,
                  end > start
            else { continue }
            for step in 1...count {
                let fraction = Double(step) / Double(count + 1)
                lines[a + step].stamp = roundToCentiseconds(start + (end - start) * fraction)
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
