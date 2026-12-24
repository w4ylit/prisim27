import SwiftUI

/// Settings: library maintenance, the equalizer, and where the streaming
/// foundation will hang its account + quality options.
struct SettingsScreen: View {
    @AppStorage(ArtworkSource.storageKey) private var artworkSource = ArtworkSource.youTube
    @AppStorage(ArtworkQuality.storageKey) private var artworkQuality = ArtworkQuality.highest
    @ObservedObject private var lyricsPrefs = LyricsPrefs.shared
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @EnvironmentObject private var player: LocalPlayer
    @State private var showImporter = false
    @EnvironmentObject private var downloads: DownloadStore
    @State private var showSignIn = false
    @State private var showDeviceSignIn = false
    @State private var showLogShare = false
    @State private var logFile: URL?
    @State private var logError: String?
    @ObservedObject private var dev = DevOptions.shared
    @ObservedObject private var session = YouTubeSession.shared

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
                        row(title: "Bit-perfect", detail: player.bitPerfectMode ? "No DSP" : "Off") {
                            Toggle("", isOn: Binding(
                                get: { player.bitPerfectMode },
                                set: { player.bitPerfectMode = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Skip on dislike", detail: app.skipOnDislike ? "Next track" : "Off") {
                            Toggle("", isOn: $app.skipOnDislike)
                                .labelsHidden()
                                .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Sleep timer", detail: sleepDetail) {
                            Menu {
                                Button("Off") { player.clearSleepTimer() }
                                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                                    Button("\(minutes) minutes") { player.setSleep(minutes: minutes) }
                                }
                                Button("End of track") { player.setSleepEndOfTrack() }
                            } label: {
                                Text("Change")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                        Divider().background(Theme.edge)
                        row(title: "ReplayGain", detail: "From tags") {
                            Toggle("", isOn: Binding(
                                get: { player.replayGainEnabled },
                                set: { player.replayGainEnabled = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Fade on pause", detail: "No clicks") {
                            Toggle("", isOn: Binding(
                                get: { player.fadeOnPause },
                                set: { player.fadeOnPause = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Online lyrics", detail: "LRCLIB, SimpMusic, Limusic") {
                            Toggle("", isOn: Binding(
                                get: { player.onlineLyricsEnabled },
                                set: { player.onlineLyricsEnabled = $0 }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                        }
                        Divider().background(Theme.edge)
                        row(title: "Lyric source", detail: lyricsPrefs.provider.title) {
                            Menu {
                                ForEach(OnlineLyricsProvider.allCases) { choice in
                                    Button(choice.title) {
                                        lyricsPrefs.provider = choice
                                        player.reloadLyrics()
                                    }
                                }
                            } label: {
                                Text("Change")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.accent)
                            }
                        }
                        Divider().background(Theme.edge)
                        row(title: "Lyric style", detail: lyricsPrefs.style.title) {
                            Menu {
                                ForEach(LyricsStyle.allCases) { style in
                                    Button(style.title) { lyricsPrefs.style = style }
                                }
                            } label: {
                                Text("Change")
                                    .font(Theme.detail(13))
                                    .foregroundColor(Theme.accent)
                            }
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

                    SectionLabel(text: "Account")
                    VStack(alignment: .leading, spacing: 8) {
                        if (session.isSignedIn && session.verified != false) || YouTubeAuth.isSignedIn {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                Text(YouTubeAuth.isSignedIn
                                     ? "Signed in with a code"
                                     : "Signed in with a web view")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Spacer(minLength: 0)
                            }
                            Text("Your account's own library, playlists and history, using the session the web view left behind.")
                                .font(Theme.micro(10))
                                .foregroundColor(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Sign out") {
                                Task { await YouTubeAuth.signOut() }
                            }
                                .font(Theme.detail(12))
                                .foregroundColor(Theme.accent)
                        } else {
                            Text("Not signed in. Search and playback work without an account; signing in adds your library and playlists.")
                                .font(Theme.micro(10))
                                .foregroundColor(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button {
                                showDeviceSignIn = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.crop.circle")
                                        .font(.system(size: 12))
                                    Text("Sign in with a code")
                                        .font(Theme.detail(13))
                                }
                                .foregroundColor(Theme.accent)
                            }
                            .buttonStyle(.plain)

                            Text("No password is typed into this app: it shows a code and you approve it on a device you already trust.")
                                .font(Theme.micro(9))
                                .foregroundColor(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button {
                                showSignIn = true
                            } label: {
                                Text("Or sign in in a web view")
                                    .font(Theme.micro(10))
                                    .foregroundColor(Theme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel(radius: Theme.corner)

                    SectionLabel(text: "Add-ons")
                    AddonSettingsPanel()

                    SectionLabel(text: "Diagnostics")
                    VStack(alignment: .leading, spacing: 5) {
                        if let stall = Trace.lastStall {
                            HStack(alignment: .top, spacing: 6) {
                                Text("·").foregroundColor(Theme.textSecondary)
                                Text("Main thread stalled \(stall)")
                                    .foregroundColor(Theme.accent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text("No main-thread stalls recorded.")
                                .foregroundColor(Theme.textSecondary)
                        }
                        ForEach(Array(Trace.recent.prefix(6)), id: \.self) { line in
                            Text(line)
                                .foregroundColor(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        Button {
                            do {
                                logFile = try Trace.exportFile(count: 300)
                                logError = nil
                                showLogShare = true
                            } catch {
                                logError = "Could not write the log file: \(error.localizedDescription)"
                            }
                        } label: {
                            Text("Export last 20 logs (.txt)")
                                .foregroundColor(Theme.accent)
                                .padding(.top, 6)
                        }
                        .buttonStyle(.plain)
                        if let logError {
                            Text(logError).foregroundColor(Theme.accent)
                        }
                    }
                    .sheet(isPresented: $showLogShare) {
                        if let logFile {
                            ShareSheet(items: [logFile])
                        }
                    }
                    .font(Theme.mono(10))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .panel(radius: Theme.corner)

                    if let error = player.lastError {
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
                        Divider().background(Theme.edge)
                        row(
                            title: "Downloads",
                            detail: downloads.tracks.isEmpty
                                ? "None"
                                : "\(Fmt.count(downloads.tracks.count, "song")) · \(Fmt.bytes(downloads.bytesOnDisk))"
                        ) {
                            EmptyView()
                        }
                    }
                    .panel(radius: Theme.corner)

                    SectionLabel(text: "Artwork")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Where covers come from. JioSaavn matches each song to its own entry and uses that cover; when nothing matches, the YouTube Music picture is used.")
                            .font(Theme.micro(9))
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Picker("Artwork source", selection: $artworkSource) {
                            ForEach(ArtworkSource.allCases) { source in
                                Text(source.title).tag(source)
                            }
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .onChange(of: artworkSource) { _ in
                            StreamCache.shared.artworkSourceChanged()
                        }

                        Text("Quality. \(artworkQuality.detail). Covers already saved keep their size until they are cleared.")
                            .font(Theme.micro(9))
                            .foregroundColor(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                        Picker("Artwork quality", selection: $artworkQuality) {
                            ForEach(ArtworkQuality.allCases) { quality in
                                Text(quality.title).tag(quality)
                            }
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .onChange(of: artworkQuality) { _ in
                            StreamCache.shared.artworkSourceChanged()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .panel(radius: Theme.corner)

                    SectionLabel(text: "Appearance")
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: $app.glassEnabled) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Translucent surfaces")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("Panels let the artwork and the cover behind them show through. Turn off for flat, cheaper panels.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                        Divider().background(Theme.edge)

                        Toggle(isOn: $app.coverAccentEnabled) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Colour from the cover")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("Buttons and sliders take the lightest colour in the artwork. Turn off to use the app's own accent.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                        Divider().background(Theme.edge)

                        Toggle(isOn: $app.playerFullscreenArt) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Full screen artwork")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("The cover stretched behind the whole player, blurred toward the bottom, with the sharp cover on top.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                        Divider().background(Theme.edge)

                        Toggle(isOn: $app.playerBackdropBlur) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Blurred artwork backdrop")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("The cover, blurred, behind the player. Off is a solid backdrop — opaque and cheaper.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                        Toggle(isOn: $app.playerBackdropMotion) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Backdrop motion")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("A slow drift of the blurred cover. Experimental: it animates a full-screen image continuously.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))

                        Toggle(isOn: $app.playerBackdropCover) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Cover backdrop")
                                    .font(Theme.body(13))
                                    .foregroundColor(Theme.textPrimary)
                                Text("The cover large and sharp at the top of the player, fading into the blur above the controls.")
                                    .font(Theme.micro(9))
                                    .foregroundColor(Theme.textTertiary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                    }
                    .padding(12)
                    .panel(radius: Theme.corner)

                    if dev.workbenchOpen {
                        SectionLabel(text: "Workbench")
                        DevSection()
                            .padding(12)
                            .panel(radius: Theme.corner)
                    }

                    SectionLabel(text: "Importing")
                    Text("Copy audio into the app's folder in the Files app (On My iPhone → Prism), then tap Rescan. FLAC, ALAC, WAV, AIFF, CAF, MP3 and AAC are decoded natively at their own sample rate.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionLabel(text: "About")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prism")
                            .onLongPressGesture { dev.workbenchOpen.toggle() }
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

                    Text("v0.1 · push \(BuildInfo.push) · iOS 15")
                        .onLongPressGesture { dev.workbenchOpen.toggle() }
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.textTertiary)
                }
                .padding(.horizontal, Theme.gutter)
                .background(StickyScrollTracker(space: "settings"))
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .prismStickyTabHeader(title: ShellTab.settings.title, space: "settings")
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showDeviceSignIn) {
            DeviceSignInView()
        }
        .sheet(isPresented: $showSignIn) {
            SignInView()
        }
        .sheet(isPresented: $showImporter) {
            FileImporter { urls in
                showImporter = false
                if !urls.isEmpty { library.importFiles(urls) }
            }
        }
    }

    private var sleepDetail: String {
        if player.sleepAtEndOfTrack { return "End of track" }
        if let minutes = player.sleepRemainingMinutes { return "\(minutes) min left" }
        return "Off"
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
