import SwiftUI

/// Persisted appearance switches. All user-facing personalization lives here
/// so new toggles have an obvious home.
enum AppearanceSettings {
    static let backgroundStyleKey = "playerBackgroundStyle"
    static let amoledKey = "amoledBlack"
    static let lyricsStyleKey = "lyricsStyle"
}

/// Which lyrics presentation the player uses (Settings → Lyrics).
enum LyricsDisplayStyle: String, CaseIterable, Identifiable {
    case apple
    case mornye

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: return "Apple Music"
        case .mornye: return "Mornye"
        }
    }
}

struct SettingsSheet: View {
    @AppStorage(AppearanceSettings.backgroundStyleKey)
    private var backgroundStyleRaw = PlayerBackgroundStyle.blurred.rawValue
    @AppStorage(AppearanceSettings.amoledKey)
    private var amoled = false
    @AppStorage(AppearanceSettings.lyricsStyleKey)
    private var lyricsStyleRaw = LyricsDisplayStyle.apple.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.05, blue: 0.07).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Settings")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.headline)
                        .foregroundColor(.appleMusicRed)
                }
                .padding(.top, 16)

                Text("NOW PLAYING")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.top, 4)

                card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Background")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                        Picker("Background", selection: $backgroundStyleRaw) {
                            ForEach(PlayerBackgroundStyle.allCases) { style in
                                Text(style.label).tag(style.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        .tint(.appleMusicRed)
                    }
                }

                card {
                    Toggle(isOn: $amoled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("True Black")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.white)
                            Text("Pure black backgrounds (AMOLED)")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.5))
                        }
                    }
                    .tint(.appleMusicRed)
                }

                card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lyrics")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.6))
                        Picker("Lyrics", selection: $lyricsStyleRaw) {
                            ForEach(LyricsDisplayStyle.allCases) { style in
                                Text(style.label).tag(style.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        .tint(.appleMusicRed)
                    }
                }

                Text("ABOUT")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.top, 6)

                card {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Prism 27")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(.white)
                            Text("Your library, on-device only")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.5))
                        }
                        Spacer()
                        Text("1.0")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.45))
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 16)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
