import SwiftUI

/// Persisted appearance switches. All user-facing personalization lives here
/// so new toggles have an obvious home.
enum AppearanceSettings {
    static let appThemeKey = "appTheme"
    static let backgroundStyleKey = "playerBackgroundStyle"
    static let amoledKey = "amoledBlack"
    static let lyricsStyleKey = "lyricsStyle"
}

/// Which lyrics presentation the player uses (Settings → Lyrics).
enum LyricsDisplayStyle: String, CaseIterable, Identifiable {
    case apple
    case mornye
    case simple

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: return "Apple Music"
        case .mornye: return "Mornye"
        case .simple: return "Simple Lyrics"
        }
    }
}

struct SettingsSheet: View {
    @AppStorage(AppearanceSettings.appThemeKey)
    private var appThemeRaw = AppThemeMode.dark.rawValue
    @AppStorage(AppearanceSettings.backgroundStyleKey)
    private var backgroundStyleRaw = PlayerBackgroundStyle.blurred.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false
    @AppStorage(AppearanceSettings.lyricsStyleKey)
    private var lyricsStyleRaw = LyricsDisplayStyle.apple.rawValue
    @Environment(\.dismiss) private var dismiss

    private var theme: AppTheme { .current(appThemeRaw, amoled: amoled) }

    var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Settings")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(theme.primaryText)
                        Spacer()
                        Button("Done") { dismiss() }
                            .font(.headline)
                            .foregroundColor(theme.accent)
                    }
                    .padding(.top, 14)

                    sectionLabel("APPEARANCE")

                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Theme")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(theme.secondaryText)
                            Picker("Theme", selection: $appThemeRaw) {
                                Text("Dark").tag(AppThemeMode.dark.rawValue)
                                Text("Light").tag(AppThemeMode.light.rawValue)
                            }
                            .pickerStyle(.segmented)
                            .tint(theme.accent)
                        }
                    }

                    sectionLabel("NOW PLAYING")

                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Background")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(theme.secondaryText)
                            Picker("Background", selection: $backgroundStyleRaw) {
                                ForEach(PlayerBackgroundStyle.allCases) { style in
                                    Text(style.label).tag(style.rawValue)
                                }
                            }
                            .pickerStyle(.segmented)
                            .tint(theme.accent)
                        }
                    }

                    card {
                        Toggle(isOn: $amoled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("True Black")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundColor(theme.primaryText)
                                Text("Pure black backgrounds (AMOLED)")
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                            }
                        }
                        .tint(theme.accent)
                    }

                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Lyrics")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(theme.secondaryText)
                            Picker("Lyrics", selection: $lyricsStyleRaw) {
                                ForEach(LyricsDisplayStyle.allCases) { style in
                                    Text(style.label).tag(style.rawValue)
                                }
                            }
                            .pickerStyle(.segmented)
                            .tint(theme.accent)
                        }
                    }

                    sectionLabel("ABOUT")

                    card {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Prism 27")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundColor(theme.primaryText)
                                Text("Your library, on-device only")
                                    .font(.system(size: 12))
                                    .foregroundColor(theme.secondaryText)
                            }
                            Spacer()
                            Text("1.0")
                                .font(.system(size: 14))
                                .foregroundColor(theme.tertiaryText)
                        }
                    }

                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(theme.tertiaryText)
            .padding(.top, 4)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(theme.elevated)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
