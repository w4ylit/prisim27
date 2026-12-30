import SwiftUI
import Perception

/// Knobs that exist to be turned while looking at the screen.
///
/// Everything here is a number I have had to guess at least once: how far the
/// backdrop drifts, how quickly the sliders swell, how large lyrics are, whether the
/// current line is bold. None of it belongs in the main settings — it is a workbench,
/// revealed by long-pressing the version number, and every value is persisted so a
/// tuning session survives a rebuild.
/// Where a song's audio comes from when it plays. Download saves the whole song first, which is
/// what the app does today. Streaming plays from the network at once. Mixed streams and saves
/// the song in the background. Streaming covers YouTube Music songs; a song that cannot stream
/// is downloaded as before.
enum SongSource: String, CaseIterable, Identifiable {
    case download
    case streaming
    case mixed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .download: return "Download"
        case .streaming: return "Streaming"
        case .mixed: return "Mixed"
        }
    }

    var note: String {
        switch self {
        case .download: return "Each song is saved to the phone before it plays. This is what the app does now."
        case .streaming: return "Songs start from YouTube Music without waiting for the whole file. Streamed songs have no EQ yet."
        case .mixed: return "Songs stream, and are saved in the background after 20 seconds. The saved copy is removed when the song ends."
        }
    }
}

/// Whether long lists lay out their rows lazily. Its own object, because `DevOptions` publishes on every
/// layout measurement and the rows observing it should not hear about those.
final class ListLayout: ObservableObject {
    static let shared = ListLayout()

    /// Off: every row is laid out up front, as before. On: only the rows on screen are laid out.
    @Published var virtualized: Bool {
        didSet { UserDefaults.standard.set(virtualized, forKey: Keys.virtualized) }
    }

    private enum Keys {
        static let virtualized = "prism.dev.lazyLists.v1"
    }

    private init() {
        // On by default: long lists build rows as they scroll in, which is what keeps the 200+ song pages smooth.
        virtualized = UserDefaults.standard.object(forKey: Keys.virtualized) as? Bool ?? true
    }
}

/// Whether the ported SwiftyTube client (YouTube Music data: search, artist and album pages, discovery,
/// Discord) is used. Off by default, so a failure in the port cannot reach the screens that work today.
/// Its own object, for the same reason as `ListLayout`.
final class PortSwitches: ObservableObject {
    static let shared = PortSwitches()

    @Published var swiftyTube: Bool {
        didSet { UserDefaults.standard.set(swiftyTube, forKey: Keys.swiftyTube) }
    }

    /// Video playback: on takes the muxed address (picture and sound), when SwiftyTube gives one;
    /// off takes only the audio-only address. Built on, so the muxed path is what runs by default.
    /// BitChord's YouTube resolver, tried first for YouTube Music songs and videos. Off, the
    /// SwiftyTube and `YouTubeAudio` paths run as before.
    @Published var bitChordStreams: Bool {
        didSet { UserDefaults.standard.set(bitChordStreams, forKey: Keys.bitChordStreams) }
    }

    @Published var videoMuxed: Bool {
        didSet { UserDefaults.standard.set(videoMuxed, forKey: Keys.videoMuxed) }
    }

    private enum Keys {
        static let swiftyTube = "prism.dev.swiftyTube.v1"
        static let videoMuxed = "prism.dev.videoMuxed.v1"
        static let bitChordStreams = "prism.dev.bitChordStreams.v2"
    }

    private init() {
        swiftyTube = UserDefaults.standard.object(forKey: Keys.swiftyTube) as? Bool ?? false
        videoMuxed = UserDefaults.standard.object(forKey: Keys.videoMuxed) as? Bool ?? true
        bitChordStreams = UserDefaults.standard.object(forKey: Keys.bitChordStreams) as? Bool ?? true
    }
}

final class DevOptions: ObservableObject {
    static let shared = DevOptions()

    /// Download, Streaming or Mixed. See `SongSource`.
    @Published var songSource: SongSource {
        didSet { defaults.set(songSource.rawValue, forKey: Keys.songSource) }
    }

    /// Multiplier on the colour field's travel. 1.0 is the shape as written.
    @Published var motion: Double { didSet { save() } }
    /// Multiplier on the sliders' spring stiffness. 1.0 is the default feel.
    @Published var scrubSpeed: Double { didSet { save() } }
    /// Multiplier on lyric type size.
    @Published var lyricScale: Double { didSet { save() } }
    /// The current line bold, or merely brighter.
    @Published var boldCurrent: Bool { didSet { save() } }
    /// The current lyric line drawn above the player pill.
    @Published var showCurrentLine: Bool { didSet { save() } }
    /// The slide-in when the current line changes. Turn it off if it misbehaves.
    @Published var showLineAnimation: Bool { didSet { save() } }
    /// Blur radius for the cached backdrop.
    @Published var backdropBlur: Double { didSet { save() } }
    /// How strongly the field is blended over the wash.
    @Published var fieldOpacity: Double { didSet { save() } }
    /// How the colour joins the artwork behind the player under Slow background motion: 0 is a hard
    /// edge with no mixing, 1 a smooth blend across the cover.
    @Published var backdropMix: Double { didSet { save() } }
    /// Trail the sheets' dismissal by this much, to feel the difference.
    @Published var sheetDragThreshold: Double { didSet { save() } }

    // Measured, not declared. These are read out of the live view hierarchy and shown
    // in the workbench, so a layout argument can be settled by a screenshot instead of
    // another guess about which view owns the space.
    @Published var measuredDock: CGFloat = 0
    @Published var measuredTabs: CGFloat = 0
    @Published var measuredChrome: CGFloat = 0
    @Published var measuredInset: CGFloat = 0

    /// How far the artwork recedes when the lyrics take the screen.
    @Published var lyricsScaleDown: Double { didSet { save() } }
    /// How opaque the lyrics panel's glass is. Low lets the field through.
    @Published var lyricsPanelTint: Double { didSet { save() } }
    /// How long that recede takes.
    @Published var lyricsFade: Double { didSet { save() } }

    /// 0 auto, 1 force dark ink, 2 force light ink. Not a preference — a way to settle
    /// whether the inversion is being computed at all, in one build instead of three.
    /// Dark by default: the player is a dark room, and a pale panel was the thing that
    /// looked wrong.
    @Published var inkForce: Int { didSet { save() } }
    /// Which colours the background takes from the record. See `PaletteSource`.
    @Published var paletteSource: Int { didSet { save() } }
    /// How strongly the route pill and the mode chips are filled.
    @Published var pillTint: Double { didSet { save() } }
    /// How much the player's pill is tinted and thickened: the translucency knob.
    @Published var pillStrength: Double { didSet { save() } }
    /// How much of the cover's colour the translucent pills take on. 0 is the plain grey pill.
    @Published var pillCover: Double { didSet { save() } }
    /// Blur on the artwork while the lyrics are open, so the lines can be read.
    @Published var lyricsArtBlur: Double { didSet { save() } }
    /// Full screen artwork: the blur bands' strength, as a multiple of the default radii.
    @Published var fullscreenBlur: Double { didSet { save() } }
    /// Full screen artwork: the sharp cover's size, as a multiple of the screen width.
    @Published var fullscreenZoom: Double { didSet { save() } }
    /// Full screen artwork: where the blur has fully taken over, as a fraction of the screen height.
    @Published var fullscreenFade: Double { didSet { save() } }
    /// Lyrics: how long the new line takes to jump before it is painted white, in milliseconds.
    @Published var lyricsPaintDelay: Double { didSet { save() } }
    /// The backup of the cover backdrop from before the artwork layer: the square cover under the gradient.
    @Published var classicCoverBackdrop: Bool { didSet { save() } }
    /// The moving colour field drawn by Core Animation (on) or by SwiftUI (off, the backup).
    @Published var coreAnimationField: Bool { didSet { save() } }
    /// Which YouTube player clients are asked first for audio: "default", "phone" or "web".
    /// A workbench knob, for finding the one that still answers.
    @Published var audioClientOrder: String { didSet { save() } }
    /// How far the lyrics dissolve at the top and bottom of the list, in points.
    @Published var lyricsEdgeFade: Double { didSet { save() } }
    /// Apple style: the delay between one line and the next, away from the current line, in ms.
    @Published var lyricsWaveDelay: Double { didSet { save() } }
    /// Apple style: the spring's damping. Lower bounces more; 1 does not overshoot at all.
    @Published var lyricsWaveBounce: Double { didSet { save() } }
    /// Apple style: how far each line starts displaced when the focus moves, as a multiple of the
    /// distance the list travels.
    @Published var lyricsWaveJump: Double { didSet { save() } }

    /// The translucent capsule behind the volume bar in the player. Off: the bar sits on the
    /// backdrop with no capsule. On: the capsule is drawn again, for comparing the two.
    @Published var volumePill: Bool { didSet { save() } }

    /// Draw the frame counter over everything.
    @Published var showFPS: Bool { didSet { save() } }

    /// Whether the workbench is showing. Shared, because it is now opened from more
    /// than one place: the version number, the Prism title, and a long press on the
    /// Library tab.
    @Published var workbenchOpen = false

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let motion = "prism.dev.motion.v2"
        static let scrub = "prism.dev.scrub"
        static let lyrics = "prism.dev.lyrics"
        static let bold = "prism.dev.boldCurrent.v2"
        static let currentLine = "prism.dev.currentLine.v1"
        static let lineAnimation = "prism.dev.lineAnimation.v1"
        static let blur = "prism.dev.blur.v2"
        static let field = "prism.dev.fieldOpacity.v2"
        static let backdropMix = "prism.dev.backdropMix.v2"
        static let drag = "prism.dev.drag"
        static let fps = "prism.dev.fps"
        static let lyricsScaleDown = "prism.dev.lyricsScaleDown.v2"
        static let lyricsFade = "prism.dev.lyricsFade.v2"
        static let lyricsPanel = "prism.dev.lyricsPanel"
        static let inkForce = "prism.dev.inkForce.v1"
        static let paletteSource = "prism.dev.paletteSource.v2"
        static let pillTint = "prism.dev.pillTint.v2"
        static let pillStrength = "prism.dev.pillStrength.v2"
        static let pillCover = "prism.dev.pillCover.v1"
        static let lyricsArtBlur = "prism.dev.lyricsArtBlur.v1"
        static let fullscreenBlur = "prism.dev.fullscreenBlur.v2"
        static let fullscreenZoom = "prism.dev.fullscreenZoom.v1"
        static let fullscreenFade = "prism.dev.fullscreenFade.v2"
        static let lyricsPaintDelay = "prism.dev.lyricsPaintDelay.v1"
        static let coreAnimationField = "prism.dev.coreAnimationField.v1"
        static let classicCover = "prism.dev.classicCover.v1"
        static let audioClientOrder = "prism.dev.audioClientOrder.v1"
        static let lyricsEdgeFade = "prism.dev.lyricsEdgeFade.v1"
        static let volumePill = "prism.dev.volumePill.v1"
        static let waveDelay = "prism.dev.lyricsWaveDelay.v1"
        static let waveBounce = "prism.dev.lyricsWaveBounce.v1"
        static let waveJump = "prism.dev.lyricsWaveJump.v1"
        static let songSource = "prism.dev.songSource.v1"
    }

    private init() {
        let d = UserDefaults.standard
        /// Two, the owner's tuned value: it reads as movement without becoming weather.
        motion = d.object(forKey: Keys.motion) as? Double ?? 2
        scrubSpeed = d.object(forKey: Keys.scrub) as? Double ?? 1
        lyricScale = d.object(forKey: Keys.lyrics) as? Double ?? 1
        // Off by default: the owner's call. The current line is brighter, not heavier.
        boldCurrent = d.object(forKey: Keys.bold) as? Bool ?? false
        showCurrentLine = d.object(forKey: Keys.currentLine) as? Bool ?? true
        showLineAnimation = d.object(forKey: Keys.lineAnimation) as? Bool ?? true
        // All the way: the backdrop is a cached render made once per record, so the
        // radius costs a single pass, not a frame. The owner's call.
        backdropBlur = d.object(forKey: Keys.blur) as? Double ?? 60
        fieldOpacity = d.object(forKey: Keys.field) as? Double ?? 1
        backdropMix = d.object(forKey: Keys.backdropMix) as? Double ?? 1
        songSource = SongSource(rawValue: d.string(forKey: Keys.songSource) ?? "") ?? .download
        sheetDragThreshold = d.object(forKey: Keys.drag) as? Double ?? 90
        showFPS = d.object(forKey: Keys.fps) as? Bool ?? false
        lyricsScaleDown = d.object(forKey: Keys.lyricsScaleDown) as? Double ?? 1.0
        lyricsFade = d.object(forKey: Keys.lyricsFade) as? Double ?? 0.7
        lyricsPanelTint = d.object(forKey: Keys.lyricsPanel) as? Double ?? 0.16
        inkForce = d.object(forKey: Keys.inkForce) as? Int ?? 1
        // Vibrant + dominant: the vibrant pair for the accent, then the record's heaviest
        // colours for the backdrop.
        paletteSource = d.object(forKey: Keys.paletteSource) as? Int
            ?? PaletteSource.combined.rawValue
        pillTint = d.object(forKey: Keys.pillTint) as? Double ?? 0.16
        pillStrength = d.object(forKey: Keys.pillStrength) as? Double ?? 0.0
        pillCover = d.object(forKey: Keys.pillCover) as? Double ?? 0.25
        lyricsArtBlur = d.object(forKey: Keys.lyricsArtBlur) as? Double ?? 6
        fullscreenBlur = d.object(forKey: Keys.fullscreenBlur) as? Double ?? 0.45
        fullscreenZoom = d.object(forKey: Keys.fullscreenZoom) as? Double ?? 1
        fullscreenFade = d.object(forKey: Keys.fullscreenFade) as? Double ?? 0.45
        lyricsPaintDelay = d.object(forKey: Keys.lyricsPaintDelay) as? Double ?? 0
        classicCoverBackdrop = d.object(forKey: Keys.classicCover) as? Bool ?? false
        coreAnimationField = d.object(forKey: Keys.coreAnimationField) as? Bool ?? true
        audioClientOrder = d.object(forKey: Keys.audioClientOrder) as? String ?? "default"
        lyricsEdgeFade = d.object(forKey: Keys.lyricsEdgeFade) as? Double ?? 44
        volumePill = d.object(forKey: Keys.volumePill) as? Bool ?? false
        // Metrolist's stagger: about a tenth of the 450 ms scroll per line (45 ms).
        lyricsWaveDelay = d.object(forKey: Keys.waveDelay) as? Double ?? 45
        lyricsWaveBounce = d.object(forKey: Keys.waveBounce) as? Double ?? 0.86
        lyricsWaveJump = d.object(forKey: Keys.waveJump) as? Double ?? 1
    }

    private func save() {
        defaults.set(motion, forKey: Keys.motion)
        defaults.set(scrubSpeed, forKey: Keys.scrub)
        defaults.set(lyricScale, forKey: Keys.lyrics)
        defaults.set(boldCurrent, forKey: Keys.bold)
        defaults.set(showCurrentLine, forKey: Keys.currentLine)
        defaults.set(showLineAnimation, forKey: Keys.lineAnimation)
        defaults.set(backdropBlur, forKey: Keys.blur)
        defaults.set(fieldOpacity, forKey: Keys.field)
        defaults.set(backdropMix, forKey: Keys.backdropMix)
        defaults.set(sheetDragThreshold, forKey: Keys.drag)
        defaults.set(showFPS, forKey: Keys.fps)
        defaults.set(lyricsScaleDown, forKey: Keys.lyricsScaleDown)
        defaults.set(lyricsFade, forKey: Keys.lyricsFade)
        defaults.set(lyricsPanelTint, forKey: Keys.lyricsPanel)
        defaults.set(inkForce, forKey: Keys.inkForce)
        defaults.set(paletteSource, forKey: Keys.paletteSource)
        defaults.set(pillTint, forKey: Keys.pillTint)
        defaults.set(pillStrength, forKey: Keys.pillStrength)
        defaults.set(pillCover, forKey: Keys.pillCover)
        defaults.set(lyricsArtBlur, forKey: Keys.lyricsArtBlur)
        defaults.set(fullscreenBlur, forKey: Keys.fullscreenBlur)
        defaults.set(fullscreenZoom, forKey: Keys.fullscreenZoom)
        defaults.set(fullscreenFade, forKey: Keys.fullscreenFade)
        defaults.set(lyricsPaintDelay, forKey: Keys.lyricsPaintDelay)
        defaults.set(classicCoverBackdrop, forKey: Keys.classicCover)
        defaults.set(coreAnimationField, forKey: Keys.coreAnimationField)
        defaults.set(audioClientOrder, forKey: Keys.audioClientOrder)
        defaults.set(lyricsEdgeFade, forKey: Keys.lyricsEdgeFade)
        defaults.set(volumePill, forKey: Keys.volumePill)
        defaults.set(lyricsWaveDelay, forKey: Keys.waveDelay)
        defaults.set(lyricsWaveBounce, forKey: Keys.waveBounce)
        defaults.set(lyricsWaveJump, forKey: Keys.waveJump)
    }

    func reset() {
        motion = 2; scrubSpeed = 1; lyricScale = 1; boldCurrent = false; showCurrentLine = true; showLineAnimation = true
        backdropBlur = 60; fieldOpacity = 1; backdropMix = 1; sheetDragThreshold = 90; showFPS = false
        lyricsScaleDown = 1.0; lyricsFade = 0.7; lyricsPanelTint = 0.16
        inkForce = 1; lyricsEdgeFade = 44
        paletteSource = PaletteSource.combined.rawValue; pillTint = 0.16
        pillStrength = 0.0; pillCover = 0.25; lyricsArtBlur = 6
        lyricsWaveDelay = 45; lyricsWaveBounce = 0.86; lyricsWaveJump = 1
    }
}

/// The workbench itself.
struct DevSection: View {
    @ObservedObject private var dev = DevOptions.shared
    @ObservedObject private var layout = ListLayout.shared
    @ObservedObject private var ports = PortSwitches.shared
    /// The backdrop's blur is a switch in Settings, and off it draws nothing — which made
    /// the radius row here look broken. Both belong in the same place.
    @EnvironmentObject private var app: AppState
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    private var inkReading: String {
        let palette = player.palette.count >= 2 ? player.palette : LocalPlayer.fallbackPalette
        let mean = CoverTone.meanLuminance(
            for: player.current?.artworkData,
            key: player.current?.id ?? ""
        )
        return PlayerInk.reading(palette: palette, mean: mean, force: dev.inkForce)
    }

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Song source")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textPrimary)
                    Picker("Song source", selection: Binding(get: { dev.songSource }, set: { dev.songSource = $0 })) {
                        ForEach(SongSource.allCases) { source in
                            Text(source.title).tag(source)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    Text(dev.songSource.note)
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                row("Backdrop travel", value: dev.motion, range: 0...3, suffix: "×") { dev.motion = $0 }
                row("Slider spring", value: dev.scrubSpeed, range: 0.4...2.5, suffix: "×") { dev.scrubSpeed = $0 }
                row("Lyrics recede", value: dev.lyricsScaleDown, range: 0.80...1.0, suffix: "×") { dev.lyricsScaleDown = $0 }
                row("Lyrics fade", value: dev.lyricsFade, range: 0.10...1.0, suffix: "s") { dev.lyricsFade = $0 }
                row("Lyrics panel tint", value: dev.lyricsPanelTint, range: 0.0...0.9, suffix: "") { dev.lyricsPanelTint = $0 }
                row("Lyric size", value: dev.lyricScale, range: 0.8...1.6, suffix: "×") { dev.lyricScale = $0 }
                row("Field opacity", value: dev.fieldOpacity, range: 0...1, suffix: "") { dev.fieldOpacity = $0 }
                row("Artwork to colour", value: dev.backdropMix, range: 0...1, suffix: "") { dev.backdropMix = $0 }

                Toggle("Blurred backdrop", isOn: $app.playerBackdropBlur)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                row("Backdrop blur", value: dev.backdropBlur, range: 0...60, suffix: "pt") { dev.backdropBlur = $0 }

                row("Lyrics edge fade", value: dev.lyricsEdgeFade, range: 0...120, suffix: "pt") { dev.lyricsEdgeFade = $0 }

                row("Apple wave delay per line", value: dev.lyricsWaveDelay, range: 0...250, suffix: "ms") { dev.lyricsWaveDelay = $0 }
                row("Apple wave jump", value: dev.lyricsWaveJump, range: 0...2, suffix: "×") { dev.lyricsWaveJump = $0 }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Palette from artwork")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textPrimary)
                    Picker("Palette from artwork", selection: $dev.paletteSource) {
                        ForEach(PaletteSource.allCases) { source in
                            Text(source.title).tag(source.rawValue)
                        }
                    }
                    .pickerStyle(MenuPickerStyle())
                    Text(PaletteSource(rawValue: dev.paletteSource)?.detail ?? "")
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The colours are computed once per track, so choosing a source has to ask the
                // picture again — otherwise the picker only takes effect on the next song.
                .onChange(of: dev.paletteSource) { _ in player.refreshPalette() }

                row("Pill tint", value: dev.pillTint, range: 0...0.35, suffix: "") { dev.pillTint = $0 }
                row("Pill translucency", value: dev.pillStrength, range: 0...1, suffix: "") { dev.pillStrength = $0 }
                row("Pill cover colour", value: dev.pillCover, range: 0...1, suffix: "") { dev.pillCover = $0 }
                row("Lyrics artwork blur", value: dev.lyricsArtBlur, range: 0...30, suffix: "pt") { dev.lyricsArtBlur = $0 }
                row("Full screen blur", value: dev.fullscreenBlur, range: 0...3, suffix: "×") { dev.fullscreenBlur = $0 }
                row("Full screen zoom", value: dev.fullscreenZoom, range: 0.8...1.5, suffix: "×") { dev.fullscreenZoom = $0 }
                row("Full screen fade end", value: dev.fullscreenFade, range: 0.3...1.0, suffix: "") { dev.fullscreenFade = $0 }
                row("Lyrics paint: extra hold after the jump lands", value: dev.lyricsPaintDelay, range: 0...1000, suffix: "ms") { dev.lyricsPaintDelay = $0 }
                Toggle("Classic cover backdrop (backup)", isOn: $dev.classicCoverBackdrop)
                Toggle("Backdrop motion on Core Animation", isOn: $dev.coreAnimationField)

                VStack(alignment: .leading, spacing: 6) {
                    Text("YouTube audio mode")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textPrimary)
                    Picker("YouTube audio mode", selection: $dev.audioClientOrder) {
                        Text("Default").tag("default")
                        Text("Refreshed versions").tag("versions")
                        Text("PO token (web clients)").tag("potoken")
                        Text("Metrolist script (all clients)").tag("metrolist")
                    }
                    .pickerStyle(.menu)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Player ink")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textPrimary)
                    Picker("Player ink", selection: $dev.inkForce) {
                        Text("Auto").tag(0)
                        Text("Dark ink").tag(1)
                        Text("Light ink").tag(2)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    // What the player would decide for the record that is loaded, computed
                    // here rather than read back: the workbench is open instead of the player.
                    Text(inkReading)
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle("Volume pill", isOn: $dev.volumePill)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("Lazy lists", isOn: $layout.virtualized)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("BitChord YouTube resolver (first; cipher tier included)", isOn: $ports.bitChordStreams)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("SwiftyTube (YouTube Music data)", isOn: $ports.swiftyTube)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("Videos: muxed stream (on) or audio only (off)", isOn: $ports.videoMuxed)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("Frame counter", isOn: $dev.showFPS)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                Toggle("Bold current line", isOn: $dev.boldCurrent)
                Toggle("Current line above pill", isOn: $dev.showCurrentLine)
                Toggle("Current line animation", isOn: $dev.showLineAnimation)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Measured chrome")
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textPrimary)
                    Text(String(
                        format: "dock %.0f · tabs %.0f · chrome %.0f · inset %.0f",
                        dev.measuredDock, dev.measuredTabs, dev.measuredChrome, dev.measuredInset
                    ))
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.accent)
                }

                Button("Reset workbench") { dev.reset() }
                    .font(Theme.detail(12))
                    .foregroundColor(Theme.accent)
            }
    
        }
    }

    private func row(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        suffix: String,
        set: @escaping (Double) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textPrimary)
                Spacer()
                Text(String(format: suffix == "ms" ? "%.0f%@" : "%.2f%@", value, suffix))
                    .font(Theme.mono(10))
                    .foregroundColor(Theme.textTertiary)
            }
            Slider(
                value: Binding(get: { value }, set: set),
                in: range
            )
            .accentColor(Theme.accent)
        }
    }
}
