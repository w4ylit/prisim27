import SwiftUI

/// The lyric settings the BitChord panel reads. Prism has no toggle for these: blur by distance is
/// part of BitChord's look, and Reduce Motion comes from the system (`systemReduceMotion` in the
/// panel), so they are fixed here. The lyric size is not in this struct; it comes from Prism's
/// `LyricsPrefs` and `DevOptions` (see docs/LYRICS_PORT_STAGE.md).
struct BCLyricsSettings: Equatable {
    var lyricsBlur = true
    var reduceDynamicBlur = false
    var reduceAnimation = false

    static let prism = BCLyricsSettings()
}

private struct BCLyricsSettingsKey: EnvironmentKey {
    static let defaultValue = BCLyricsSettings.prism
}

extension EnvironmentValues {
    var bcLyricsSettings: BCLyricsSettings {
        get { self[BCLyricsSettingsKey.self] }
        set { self[BCLyricsSettingsKey.self] = newValue }
    }
}
