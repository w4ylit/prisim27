import SwiftUI

/// Settings › Lyrics: everything about the lyrics a listener chooses. Opened from a row in
/// Settings, the same way Providers is. The developer sliders are not here; they stay in the
/// Workbench.
struct LyricsScreen: View {
    @Environment(\.presentationMode) private var presentation
    @ObservedObject private var prefs = LyricsPrefs.shared
    @EnvironmentObject private var player: LocalPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    presentation.wrappedValue.dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.textPrimary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressShrinkStyle())
                .accessibilityLabel("Back")

                Text("Lyrics")
                    .font(Theme.display(28))
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    Text("Choose where lyrics come from, how they look, and how big they are. Changes show on the player straight away.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionLabel(text: "Finding lyrics")
                    card {
                        settingRow(
                            "Show lyrics from the internet",
                            "Finds lyrics for songs that have none saved on this phone."
                        ) {
                            Toggle("", isOn: Binding(
                                get: { player.onlineLyricsEnabled },
                                set: { player.onlineLyricsEnabled = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        divider
                        settingRow(
                            "Lyrics provider",
                            "The website lyrics are taken from.",
                            value: prefs.provider.title
                        ) {
                            Menu {
                                ForEach(OnlineLyricsProvider.allCases) { choice in
                                    Button(choice.title) {
                                        prefs.provider = choice
                                        // The file is the same, but the lines may come from a different place.
                                        player.reloadLyrics()
                                    }
                                }
                            } label: {
                                changeLabel
                            }
                        }
                    }

                    SectionLabel(text: "On the player")
                    card {
                        settingRow(
                            "Lyrics style",
                            "Plain shows the lines as they are. Apple Music adds the moving highlight and the soft fade of the lines around the one being sung.",
                            value: prefs.style.title
                        ) {
                            Menu {
                                ForEach(LyricsStyle.allCases) { style in
                                    Button(style.title) { prefs.style = style }
                                }
                            } label: {
                                changeLabel
                            }
                        }
                        divider
                        settingRow(
                            "Lyrics size",
                            "How large the lines are on the player.",
                            value: prefs.size.title
                        ) {
                            Menu {
                                ForEach(LyricsSize.allCases) { size in
                                    Button(size.title) { prefs.size = size }
                                }
                            } label: {
                                changeLabel
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .bottomContentInset()
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
        .background(Theme.background.ignoresSafeArea())
        .navigationBarHidden(true)
        .keepsSwipeBack()
    }

    // MARK: - Pieces

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    private var divider: some View {
        Divider().background(Theme.edge).padding(.horizontal, 12)
    }

    private var changeLabel: some View {
        Text("Change")
            .font(Theme.detail(13))
            .foregroundColor(Theme.accent)
    }

    /// A setting: its name and a plain line about it on the left, the current value and the
    /// control on the right.
    private func settingRow<Accessory: View>(
        _ title: String,
        _ help: String,
        value: String? = nil,
        @ViewBuilder control: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.body(15))
                    .foregroundColor(Theme.textPrimary)
                Text(help)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
            }
            control()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }
}
