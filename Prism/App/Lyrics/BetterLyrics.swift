import Foundation

/// BetterLyrics: word-timed lyrics (TTML) keyed by title, artist, album and length.
///
/// Ported from Metrolist (`BetterLyricsProvider.kt`). Every word carries its own start and end,
/// so the sung fill follows the voice. Line-only sources can only guess inside a line. Metrolist
/// asks this source first, and so does Auto here. It tries with the album, then without it, the
/// same way Metrolist does, because the album often differs between releases.
enum BetterLyricsSource {
    private static let endpoint = "https://lyrics-api.boidu.dev/getLyrics"
    private static let agent = "Prism/1.0 (personal use; github.com/w4ylit/prisim27)"

    static func fetch(
        title: String,
        artist: String,
        album: String,
        duration: TimeInterval
    ) async -> LyricsDocument? {
        let cleanTitle = RemoteLyrics.clean(title)
        let cleanArtist = RemoteLyrics.clean(artist)
        guard !cleanTitle.isEmpty else { return nil }

        let trimmedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAlbum.isEmpty,
           let document = await ask(title: cleanTitle, artist: cleanArtist, album: trimmedAlbum, duration: duration) {
            return document
        }
        return await ask(title: cleanTitle, artist: cleanArtist, album: nil, duration: duration)
    }

    private static func ask(
        title: String,
        artist: String,
        album: String?,
        duration: TimeInterval
    ) async -> LyricsDocument? {
        var components = URLComponents(string: endpoint)
        var items = [
            URLQueryItem(name: "s", value: title),
            URLQueryItem(name: "a", value: artist),
        ]
        if duration > 0 {
            items.append(URLQueryItem(name: "d", value: String(Int(duration.rounded()))))
        }
        if let album {
            items.append(URLQueryItem(name: "al", value: album))
        }
        components?.queryItems = items

        // A missing track answers with a non-200 status, which `RemoteLyrics.get` turns into nil.
        guard let body = await RemoteLyrics.get(components?.url, agent: agent),
              let response = try? JSONDecoder().decode(Response.self, from: body),
              !response.ttml.isEmpty
        else { return nil }

        let lines = TTMLLines.parse(response.ttml)
        guard lines.contains(where: { $0.isTimed }) else { return nil }
        return LyricsDocument(lines: lines, source: .betterLyrics)
    }

    private struct Response: Decodable {
        let ttml: String
    }
}

/// Reads TTML lyrics. Each `<p>` is one line that starts at its `begin`. Each word is a `<span>`
/// with its own `begin` and `end`. Background vocals (`x-bg`) and translations are skipped, as
/// Metrolist skips them, so they do not sit inside the line being sung.
final class TTMLLines: NSObject, XMLParserDelegate {
    static func parse(_ ttml: String) -> [LyricLine] {
        guard let data = ttml.data(using: .utf8) else { return [] }
        let reader = TTMLLines()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = reader
        // A partial parse still keeps the lines already read, so the result is used either way.
        _ = parser.parse()
        let sorted = reader.lines.sorted { $0.time < $1.time }
        return LyricParser.attachSameEndLines(LyricParser.attachSameTimeLines(sorted))
    }

    private var lines: [LyricLine] = []
    private var lineStart: TimeInterval?
    private var lineEnd: TimeInterval?
    private var lineWords: [LyricWord] = []
    private var plainText = ""
    /// Depth inside a skipped span (background vocals or a translation).
    private var skipDepth = 0
    /// Depth inside a timed word span. Nested syllable spans count as part of the word.
    private var wordDepth = 0
    private var wordStart: TimeInterval = 0
    private var wordEnd: TimeInterval = 0
    private var wordText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String]
    ) {
        if skipDepth > 0 {
            skipDepth += 1
            return
        }
        switch localName(elementName) {
        case "p":
            lineStart = Self.time(attributeDict["begin"])
            lineEnd = Self.time(attributeDict["end"])
            lineWords = []
            plainText = ""
        case "span":
            guard lineStart != nil else { return }
            let role = roleAttribute(attributeDict)
            if role == "x-bg" || role == "x-translation" || role == "x-roman" {
                skipDepth = 1
                return
            }
            if wordDepth > 0 {
                wordDepth += 1
                return
            }
            if let begin = Self.time(attributeDict["begin"]) {
                wordDepth = 1
                wordStart = begin
                wordEnd = Self.time(attributeDict["end"]) ?? begin
                wordText = ""
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipDepth == 0, lineStart != nil else { return }
        if wordDepth > 0 {
            wordText += string
        } else {
            plainText += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if skipDepth > 0 {
            skipDepth -= 1
            return
        }
        switch localName(elementName) {
        case "span":
            guard wordDepth > 0 else { return }
            wordDepth -= 1
            if wordDepth == 0 {
                let text = wordText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    lineWords.append(LyricWord(start: wordStart, end: max(wordEnd, wordStart), text: text))
                }
                wordText = ""
            }
        case "p":
            if let start = lineStart {
                emitLine(at: start)
            }
            lineStart = nil
        default:
            break
        }
    }

    /// A word-synced line keeps its words, and its text is those words. In word-synced TTML all the
    /// text sits inside the word spans, so the text outside them is empty; before this, such a line was
    /// dropped and the whole file fell back to showing its markup.
    private func emitLine(at start: TimeInterval) {
        let source = lineWords.isEmpty ? plainText : lineWords.map(\.text).joined(separator: " ")
        let text = source.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !text.isEmpty else { return }
        // The line ends where its own `end` says, or where its last word ends.
        lines.append(LyricLine(time: start, text: text, words: lineWords, end: lineEnd ?? lineWords.last?.end))
    }

    private func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    private func roleAttribute(_ attributes: [String: String]) -> String? {
        attributes.first { $0.key == "ttm:role" || $0.key.hasSuffix(":role") || $0.key == "role" }?.value
    }

    /// TTML clock values: `hh:mm:ss.mmm`, `mm:ss.mmm`, `ss.mmm`, or `ss.mmms`.
    static func time(_ value: String?) -> TimeInterval? {
        guard var text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasSuffix("s"), !text.contains(":") {
            text.removeLast()
        }
        var seconds: TimeInterval = 0
        for part in text.split(separator: ":") {
            guard let value = Double(part.replacingOccurrences(of: ",", with: ".")) else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }
}
