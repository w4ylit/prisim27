import Foundation

/// How the lines move. Plain is the panel as it has always been. Apple Music adds the sung
/// part filled in, ad-libs stepped under their line, and distant lines softened. Both stay:
/// the choice is the owner's, made in Settings or from the pen on the panel.
enum LyricsStyle: String, CaseIterable, Identifiable {
    case plain
    case apple
    /// The focus look from Trop: the sung line bold and white, the lines around it stepping down by
    /// distance. Drawn in the app's own palette, not the cover's.
    case trop
    /// The look of Mornye's lyrics view, copied in its numbers and motion (see `MornyeLyricMotion`).
    case mornye
    /// BitChord's lyric look, in its numbers: the sung line full, the lines around it stepping down
    /// in opacity and blur by distance, and the lines not yet sung at 45%. See `BitChordLyricMotion`.
    case bitchord

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: return "Plain"
        case .apple: return "Apple Music"
        case .trop: return "Trop"
        case .mornye: return "Mornye"
        case .bitchord: return "BitChord"
        }
    }
}

/// The type size of the lines. Standard is the size the panel has always used.
enum LyricsSize: String, CaseIterable, Identifiable {
    case small
    case standard
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .standard: return "Standard"
        case .large: return "Large"
        }
    }

    var points: CGFloat {
        switch self {
        case .small: return 19
        case .standard: return 23
        case .large: return 27
        }
    }
}

/// Where lyrics come from when the file has none. Auto asks BetterLyrics first (word timings),
/// then LRCLIB, then SimpMusic, then Limusic; the others are asked alone.
enum OnlineLyricsProvider: String, CaseIterable, Identifiable {
    case auto
    case betterLyrics
    case lrclib
    case simpMusic
    case limusic
    /// Ported from Trop; needs the SwiftyTube switch in Dev settings.
    case youTubeMusic
    case lrcRed
    case unison
    case paxsenix
    case musixmatch
    case netease
    case kugou
    case genius
    /// Word-timed lyrics from LyricsPlus's community servers, ported from Mornye.
    case lyricsPlus

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .betterLyrics: return "BetterLyrics"
        case .lrclib: return "LRCLIB"
        case .simpMusic: return "SimpMusic"
        case .limusic: return "Limusic"
        case .youTubeMusic: return "YouTube Music"
        case .lrcRed: return "lrc.red"
        case .unison: return "Unison"
        case .paxsenix: return "Paxsenix"
        case .musixmatch: return "Musixmatch"
        case .netease: return "Netease"
        case .kugou: return "KuGou"
        case .genius: return "Genius"
        case .lyricsPlus: return "LyricsPlus"
        }
    }
}

/// The lyrics choices, shared by Settings and the panel's pen so both show the same thing.
final class LyricsPrefs: ObservableObject {
    static let shared = LyricsPrefs()

    @Published var style: LyricsStyle {
        didSet { defaults.set(style.rawValue, forKey: Keys.style) }
    }
    @Published var size: LyricsSize {
        didSet { defaults.set(size.rawValue, forKey: Keys.size) }
    }
    @Published var provider: OnlineLyricsProvider {
        didSet { defaults.set(provider.rawValue, forKey: Keys.provider) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let style = "prism.lyrics.style.v1"
        static let size = "prism.lyrics.size.v1"
        static let provider = "prism.lyrics.provider.v2"
    }

    private init() {
        style = LyricsStyle(rawValue: defaults.string(forKey: Keys.style) ?? "") ?? .plain
        size = LyricsSize(rawValue: defaults.string(forKey: Keys.size) ?? "") ?? .standard
        provider = OnlineLyricsProvider(rawValue: defaults.string(forKey: Keys.provider) ?? "") ?? .auto
    }
}
