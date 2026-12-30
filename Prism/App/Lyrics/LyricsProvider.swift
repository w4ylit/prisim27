import AVFoundation
import Foundation

/// One track's lyrics, ready for the panel.
struct LyricsDocument {
    /// The album and artist the source names for this recording, when it names them. Used to fill in a
    /// streamed song that came without them. Nil for sources that do not say.
    var album: String? = nil
    var artist: String? = nil
    enum Source: String {
        case sidecar = "LRC file"
        case embedded = "Embedded"
        case remote = "LRCLIB"
        case simpMusic = "SimpMusic"
        case limusic = "Limusic"
        case betterLyrics = "BetterLyrics"
        case youTubeMusic = "YouTube Music"
        case lrcRed = "lrc.red"
        case unison = "Unison"
        case paxsenix = "Paxsenix"
        case musixmatch = "Musixmatch"
        case netease = "Netease"
        case kugou = "KuGou"
        case genius = "Genius"
        case lyricsPlus = "LyricsPlus"
    }

    let lines: [LyricLine]
    let source: Source

    /// Ad-libs in brackets are split out of their lines here, once, for every source and style.
    init(album: String? = nil, artist: String? = nil, lines: [LyricLine], source: Source) {
        self.album = album
        self.artist = artist
        self.lines = Adlib.separate(LyricsDocument.instrumentalMarksRemoved(lines))
        self.source = source
    }

    /// A line that is only music notes (`♪`, `♫`, ...) is an instrumental stretch, not text. It becomes a
    /// timed line with no text, so the panel shows its dots from its time until the next line starts.
    /// An untimed line that is only notes is dropped: there is no time to hang dots on.
    static func instrumentalMarksRemoved(_ lines: [LyricLine]) -> [LyricLine] {
        lines.compactMap { line in
            guard LyricParser.isMusicMarkOnly(line.text) else { return line }
            guard line.isTimed else { return nil }
            var dots = LyricLine(time: line.time, text: "", isTimed: true, end: line.end)
            dots.backing = line.backing
            return dots
        }
    }

    var isSynced: Bool { lines.contains { $0.isTimed } }
}

/// Loads lyrics for a local file: embedded metadata first, then a sidecar
/// `.lrc` beside the track. When both miss and the owner allows it, the player
/// asks `RemoteLyrics` (LRCLIB) on the network. Line-synced only, always.
enum LyricsProvider {

    static func load(for track: Track) -> LyricsDocument? {
        if let embedded = embeddedLyrics(for: track.url) {
            let trimmed = embedded.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return document(from: trimmed, source: .embedded)
            }
        }

        if let sidecar = sidecarLyrics(near: track.url) {
            return document(from: sidecar, source: .sidecar)
        }

        return nil
    }

    // MARK: - Sources

    /// ID3 `USLT` in MP3 files, the iTunes lyrics atom in M4A/AAC.
    private static func embeddedLyrics(for url: URL) -> String? {
        let asset = AVURLAsset(url: url)
        let metadata = asset.commonMetadata + asset.metadata(forFormat: .id3Metadata)
            + asset.metadata(forFormat: .iTunesMetadata)

        let identifiers = [
            AVMetadataIdentifier.id3MetadataUnsynchronizedLyric,
            AVMetadataIdentifier.iTunesMetadataLyrics,
        ]

        for identifier in identifiers {
            let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier)
            if let text = items.first?.stringValue, !text.isEmpty {
                return text
            }
        }
        return nil
    }

    /// `<track>.lrc` next to the audio file, any capitalisation.
    private static func sidecarLyrics(near url: URL) -> String? {
        let base = url.deletingPathExtension()
        let candidates = [
            base.appendingPathExtension("lrc"),
            base.appendingPathExtension("LRC"),
        ]
        for candidate in candidates {
            if let text = try? String(contentsOf: candidate, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        // Directory scan as a last resort: matching is case-insensitive on
        // file systems that are, but a differently-cased stem still matches.
        let directory = url.deletingLastPathComponent()
        let stem = base.lastPathComponent.lowercased()
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for entry in entries where entry.lowercased() == stem + ".lrc" {
                let candidate = directory.appendingPathComponent(entry)
                if let text = try? String(contentsOf: candidate, encoding: .utf8), !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }

    // MARK: - Shape

    /// Timestamps anywhere in the file mean it is LRC; otherwise the text is
    /// shown as untimed lines that never highlight and never seek.
    private static func document(from raw: String, source: LyricsDocument.Source) -> LyricsDocument {
        let text = LyricParser.unescapedMarkup(raw)
        if LyricParser.looksLikeTTML(text) {
            let lines = TTMLLines.parse(text)
            if !lines.isEmpty { return LyricsDocument(lines: lines, source: source) }
        }
        if containsTimestamp(text) {
            let lines = LyricParser.parseLRC(text)
            if !lines.isEmpty {
                return LyricsDocument(lines: lines, source: source)
            }
        }
        return LyricsDocument(lines: LyricParser.plainLines(text), source: source)
    }

    private static func containsTimestamp(_ text: String) -> Bool {
        // A line that starts with "[mm:ss" is the LRC shape.
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("["), trimmed.count > 6 else { continue }
            let inside = trimmed.dropFirst().prefix(6)
            let digitsAndColon = inside.filter { $0.isNumber || $0 == ":" || $0 == "." || $0 == "," }
            if digitsAndColon.count >= 4, inside.contains(":") { return true }
        }
        return false
    }
}
