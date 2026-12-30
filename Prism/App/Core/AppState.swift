import SwiftUI

/// App-wide UI state and the numbers Home shows. Playback and the library are
/// separate objects so a change in one never re-renders the other.
final class AppState: ObservableObject {
    @Published var selectedTab: ShellTab
    /// The tab the app opens on. Settings is not offered, so it is never a start screen.
    @Published var startTab: ShellTab {
        didSet { defaults.set(startTab.rawValue, forKey: Keys.startTab) }
    }
    @Published var showPlayer = false
    /// Translucent surfaces everywhere, or solid panels. Mirrored into `Glass`
    /// so `panel()` — applied by most views in the app — can read it without an
    /// environment lookup.
    /// The blurred cover behind the player. Off means a solid backdrop, which is
    /// opaque and cheaper — nobody needs to see Home through the player.
    /// Off by default: the owner's call. The key moved to v6 so that an install which saved the
    /// old default still gets this one.
    @Published var playerBackdropBlur: Bool = false {
        didSet { defaults.set(playerBackdropBlur, forKey: Keys.backdropBlur) }
    }
    /// The cover stretched behind the whole player, blurred in bands toward the bottom and the top,
    /// with the sharp cover on top. A third option beside the two above; off by default.
    /// Which player the app shows. Replaces the old full-screen switch.
    @Published var playerStyle: PlayerStyle = .classic {
        didSet { defaults.set(playerStyle.rawValue, forKey: Keys.playerStyle) }
    }
    /// Full screen artwork is the top layer of the player's background. True only in the
    /// Full screen style. The other backdrops keep their own switches and sit beneath it.
    var playerFullscreenArt: Bool { playerStyle == .fullScreen }
    /// The cover, large and sharp across the top of the player, fading into the blurred backdrop
    /// above the controls. A setting beside the blur, not a replacement for it: off gives back
    /// the blurred backdrop alone.
    @Published var playerBackdropCover: Bool = true {
        didSet { defaults.set(playerBackdropCover, forKey: Keys.backdropCover) }
    }
    /// Slow drift of that backdrop. Experimental by design: it animates a full-screen
    /// image forever, so it is a switch rather than a decision.
    /// Spatial audio for streamed songs (see `SpatialAudio`). Read when a song loads.
    @Published var spatialAudio: Bool = false {
        didSet { defaults.set(spatialAudio, forKey: SpatialAudio.key) }
    }
    @Published var playerBackdropMotion: Bool = false {
        didSet { defaults.set(playerBackdropMotion, forKey: Keys.backdropMotion) }
    }
    /// Skip to the next track when a dislike is set on the one playing.
    @Published var skipOnDislike: Bool = false {
        didSet { defaults.set(skipOnDislike, forKey: Keys.skipOnDislike) }
    }
    /// Buttons take their colour from the artwork, or from the app.
    @Published var coverAccentEnabled: Bool = true {
        didSet { defaults.set(coverAccentEnabled, forKey: Keys.coverAccent) }
    }
    /// A page the player asked for. The player is an overlay with no stack to push onto, so
    /// it closes, Search is selected, and Search pushes the page exactly as if it had been
    /// tapped there. Search clears it when the page is popped.
    @Published var pendingPage: PageRequest?
    /// The tab the pending page was opened on. Only that tab pushes it, so switching tabs does not
    /// pop a page that is still open.
    var pendingTab: ShellTab?

    func openFromPlayer(_ request: PageRequest) {
        // The page opens on the tab the listener is on: the player just closes over it.
        showPlayer = false
        pendingTab = selectedTab
        pendingPage = request
    }
    /// The little circle at the top of every screen opens this: the quick looks, and the way
    /// into the numbers. One flag, so four tabs do not each grow their own sheet.
    @Published var showSettings = false
    /// The Analytics sheet, opened by the chart circle at the top of each screen.

    /// The accent's name from `Theme.accentChoices`. Published because the palette is drawn
    /// from the same value, and because everything that observes this object redraws with the
    /// new colour when it changes.
    @Published var accentName: String = Theme.accentChoice {
        didSet {
            Theme.setAccent(accentName)
            defaults.set(accentName, forKey: Keys.accentName)
        }
    }

    /// The fallback the owner asked for: one switch that turns the expensive half of the look
    /// off. Solid panels, no blurred backdrop, no drifting motion, no artwork accents — which
    /// is the reference player's plainness, and the cheapest frame the app can draw.
    @Published var plainLook: Bool = false {
        didSet {
            defaults.set(plainLook, forKey: Keys.plainLook)
            guard plainLook else { return }
            glassEnabled = false
            playerBackdropBlur = false
            playerBackdropMotion = false
            coverAccentEnabled = false
        }
    }

    @Published var glassEnabled: Bool = true {
        didSet {
            Glass.enabled = glassEnabled
            defaults.set(glassEnabled, forKey: Keys.glass)
        }
    }

    @Published private(set) var listeningSeconds: Double
    @Published private(set) var playCount: Int
    @Published private(set) var recentTrackIDs: [String]
    @Published var pinnedAlbumKey: String? {
        didSet { defaults.set(pinnedAlbumKey, forKey: Keys.pinned) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let listening = "prism.listeningSeconds"
        static let startTab = "prism.startTab.v1"
        static let plays = "prism.playCount"
        static let recent = "prism.recentTrackIDs"
        static let pinned = "prism.pinnedAlbumKey"
        static let glass = "prism.glassEnabled"
        static let coverAccent = "prism.coverAccentEnabled"
        static let backdropBlur = "prism.playerBackdropBlur.v6"
        static let fullscreenArt = "prism.playerFullscreenArt.v1"
        static let playerStyle = "prism.playerStyle.v1"
        static let backdropMotion = "prism.playerBackdropMotion.v3"
        static let backdropCover = "prism.playerBackdropCover.v1"
        static let accentName = "prism.accentName"
        static let plainLook = "prism.plainLook"
        static let skipOnDislike = "prism.skipOnDislike"
    }

    init() {
        let start = ShellTab(rawValue: defaults.string(forKey: Keys.startTab) ?? "") ?? .home
        let opening: ShellTab = start == .settings ? .home : start
        startTab = opening
        selectedTab = opening
        listeningSeconds = defaults.double(forKey: Keys.listening)
        playCount = defaults.integer(forKey: Keys.plays)
        recentTrackIDs = defaults.stringArray(forKey: Keys.recent) ?? []
        pinnedAlbumKey = defaults.string(forKey: Keys.pinned)
        if defaults.object(forKey: Keys.backdropBlur) != nil {
            playerBackdropBlur = defaults.bool(forKey: Keys.backdropBlur)
        }
        if let stored = defaults.string(forKey: Keys.playerStyle), let style = PlayerStyle(rawValue: stored) {
            playerStyle = style
        } else if defaults.object(forKey: Keys.fullscreenArt) != nil, defaults.bool(forKey: Keys.fullscreenArt) {
            // The old full-screen switch carries over as the Full screen style.
            playerStyle = .fullScreen
        }
        spatialAudio = defaults.bool(forKey: SpatialAudio.key)
        if defaults.object(forKey: Keys.backdropMotion) != nil {
            playerBackdropMotion = defaults.bool(forKey: Keys.backdropMotion)
        }
        // The cover backdrop is on by default wherever backdrop motion is on, and off where it is
        // not. A saved choice always wins.
        if defaults.object(forKey: Keys.backdropCover) != nil {
            playerBackdropCover = defaults.bool(forKey: Keys.backdropCover)
        } else {
            playerBackdropCover = true
        }
        // Property observers do not run during init, so the full screen rule is applied here too.
        if defaults.object(forKey: Keys.coverAccent) != nil {
            coverAccentEnabled = defaults.bool(forKey: Keys.coverAccent)
        }
        if defaults.object(forKey: Keys.glass) != nil {
            glassEnabled = defaults.bool(forKey: Keys.glass)
        }
        Glass.enabled = glassEnabled
        if let stored = defaults.string(forKey: Keys.accentName) {
            accentName = stored
        }
        plainLook = defaults.bool(forKey: Keys.plainLook)
        if defaults.object(forKey: Keys.skipOnDislike) != nil {
            skipOnDislike = defaults.bool(forKey: Keys.skipOnDislike)
        }
        // Restoring the accent itself: the stored choice is the one `Theme` reads, and the
        // published copy is only for the swatches.
        Theme.setAccent(accentName)
    }

    /// Called when the player starts a track: counts a play and pushes it onto
    /// the recently-played strip.
    func recordPlay(_ track: Track) {
        // A pending remote track is shown in the player before it is real. It
        // has no audio and no identity worth keeping in history.
        guard track.url.scheme != "prism-pending" else { return }
        playCount += 1
        defaults.set(playCount, forKey: Keys.plays)

        PlayLog.shared.recordPlay(of: track)

        recentTrackIDs.removeAll { $0 == track.id }
        recentTrackIDs.insert(track.id, at: 0)
        if recentTrackIDs.count > 20 { recentTrackIDs = Array(recentTrackIDs.prefix(20)) }
        defaults.set(recentTrackIDs, forKey: Keys.recent)
    }

    /// Called on pause/close with the elapsed time actually listened to.
    ///
    /// The track is passed as well as the time: a total cannot answer "which artist", and the
    /// log is where the answers live.
    func recordListening(_ seconds: Double, track: Track? = nil) {
        guard seconds > 1 else { return }
        listeningSeconds += seconds
        defaults.set(listeningSeconds, forKey: Keys.listening)
        if let track { PlayLog.shared.recordListening(of: track, seconds: seconds) }
    }

    func recentlyPlayed(in library: [Track]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        return recentTrackIDs.compactMap { byID[$0] }
    }
}


/// The player the app shows. Classic is the squared player, Full screen is the cover filling the
/// player, and Apple Music is the port of BitChord's player.
enum PlayerStyle: String, CaseIterable, Identifiable {
    case classic, fullScreen, appleMusic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .fullScreen: return "Full screen"
        case .appleMusic: return "Apple Music"
        }
    }
}
