import SwiftUI

/// Settings: library maintenance, the equalizer, and where the streaming
/// foundation will hang its account + quality options.
struct SettingsScreen: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @EnvironmentObject private var player: LocalPlayer
    @State private var showImporter = false

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Settings")
                        .font(Theme.display(30))
                        .foregroundColor(Theme.textPrimary)
                        .padding(.top, 4)

                    SectionLabel(text: "Music")
                    VStack(spacing: 0) {
                        row(title: "Equalizer", detail: EqualizerPresets.preset(id: player.equalizerPresetID).name) {
                            Menu {
                                ForEach(EqualizerPresets.all) { preset in
                                    Button(preset.name) { player.equalizerPresetID = preset.id }
                                }
                            } label: {
                                Text("Change")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                        Divider().background(Theme.edge)
                        row(title: "Shuffle", detail: player.shuffle ? "On" : "Off") {
                            Toggle("", isOn: Binding(
                                get: { player.shuffle },
                                set: { player.shuffle = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Repeat", detail: player.repeatMode.rawValue.capitalized) {
                            Menu {
                                ForEach(repeatModes, id: \.rawValue) { mode in
                                    Button(mode.rawValue.capitalized) { player.repeatMode = mode }
                                }
                            } label: {
                                Text("Change")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                    }
                    .panel(radius: Theme.corner)

                    if let error = player.lastError {
                        SectionLabel(text: "Diagnostics")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Last playback problem")
                                .font(Theme.title(13))
                                .foregroundColor(Theme.textPrimary)
                            Text(error)
                                .font(Theme.mono(10))
                                .foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .panel(radius: Theme.corner)
                    }

                    SectionLabel(text: "Library")
                    VStack(spacing: 0) {
                        row(title: "Add files", detail: "") {
                            Button("Choose…") { showImporter = true }
                                .font(Theme.detail(13))
                                .foregroundColor(Theme.accent)
                        }
                        Divider().background(Theme.edge)
                        row(title: "Files", detail: Fmt.count(library.tracks.count, "song")) {
                            Button(library.isScanning ? "Scanning…" : "Rescan") {
                                library.scan()
                            }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                            .disabled(library.isScanning)
                        }
                        Divider().background(Theme.edge)
                        row(title: "Storage used", detail: Fmt.bytes(library.totalBytes)) {
                            EmptyView()
                        }
                        Divider().background(Theme.edge)
                        row(title: "Hi-res", detail: Fmt.percent(library.hiResShare)) {
                            EmptyView()
                        }
                        Divider().background(Theme.edge)
                        row(title: "Total time", detail: Fmt.listening(library.totalDuration)) {
                            EmptyView()
                        }
                    }
                    .panel(radius: Theme.corner)

                    SectionLabel(text: "Importing")
                    Text("Copy audio into the app's folder in the Files app (On My iPhone → Prism), then tap Rescan. FLAC, ALAC, WAV, AIFF, CAF, MP3 and AAC are decoded natively at their own sample rate.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionLabel(text: "Lab")
                    VStack(spacing: 0) {
                        NavigationLink(destination: LyricLabHome()) {
                            HStack(spacing: 10) {
                                Image(systemName: "waveform")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(Theme.accent)
                                    .frame(width: 20)
                                Text("Lyric Lab")
                                    .font(Theme.body(15))
                                    .foregroundColor(Theme.textPrimary)
                                Spacer(minLength: 8)
                                Text("LRC stamps · player UI")
                                    .font(Theme.body(12))
                                    .foregroundColor(Theme.textSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.textTertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .panel(radius: Theme.corner)

                    SectionLabel(text: "About")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prism")
                            .font(Theme.title(15))
                            .foregroundColor(Theme.textPrimary)
                        Text("Personal offline player. Built on AVAudioEngine, with the BitChord queue vendored in.")
                            .font(Theme.body(13))
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .panel(radius: Theme.corner)

                    Text("v0.1 · iOS 15")
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.textTertiary)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 12)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showImporter) {
            FileImporter { urls in
                showImporter = false
                if !urls.isEmpty { library.importFiles(urls) }
            }
        }
    }

    private var repeatModes: [LocalPlayer.RepeatMode] {
        LocalPlayer.RepeatMode.allCases
    }

    private func row<Accessory: View>(
        title: String,
        detail: String,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(Theme.body(15))
                .foregroundColor(Theme.textPrimary)
            Spacer(minLength: 8)
            Text(detail)
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
            accessory()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
    }
}
