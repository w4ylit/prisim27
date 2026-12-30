import SwiftUI
import Perception

/// Settings, ordered by how often a listener needs them: the account and playback first, the
/// things that change the look after that, and the diagnostics and the credits last.
///
/// Every row says what it does in plain words. The technical names (bit-perfect, ReplayGain,
/// cookies, the add-on protocol) are kept out of the titles and explained in the line beneath.
struct SettingsScreen: View {
    @AppStorage(ArtworkSource.storageKey) private var artworkSource = ArtworkSource.youTube
    @AppStorage(ArtworkQuality.storageKey) private var artworkQuality = ArtworkQuality.highest
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LocalLibrary
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @EnvironmentObject private var downloads: DownloadStore
    @State private var showImporter = false
    @State private var showSignIn = false
    @State private var showTokenSignIn = false
    @State private var showLogShare = false
    @State private var logFile: URL?
    @State private var logError: String?
    @ObservedObject private var dev = DevOptions.shared
    @AppStorage(SponsorBlockSettings.key) private var sponsorBlockOn = false
    @ObservedObject private var session = YouTubeSession.shared
    @ObservedObject private var providers = ProviderPrefs.shared

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // One row per page, most used first. Each opens its own page, the way
                        // BitChord's settings do, rather than one long list to scroll through.
                        VStack(spacing: 10) {
                            hubLink("Account", "Sign in, and what your account brings.", icon: "person.crop.circle") {
                                SettingsSubpage(title: "Account") {
                                    SectionLabel(text: "Account")
                                    accountCard
                                }
                            }
                            hubLink("Playback", "Shuffle, repeat, sound, and how songs start.", icon: "play.circle") {
                                SettingsSubpage(title: "Playback") {
                                    playbackCard
                                }
                            }
                            hubLink("Lyrics", "Where lyrics come from, how they look, and how big they are.", icon: "quote.bubble") {
                                LyricsScreen()
                            }
                            hubLink("Sources", "Turn each place songs come from on or off, and set their order.", icon: "antenna.radiowaves.left.and.right") {
                                ProvidersScreen()
                            }
                            hubLink("Your music", "The songs and folders on this phone.", icon: "music.note.list") {
                                SettingsSubpage(title: "Your music") {
                                    yourMusicCard
                                }
                            }
                            hubLink("Appearance", "How the app looks, where it opens, and how covers and the player look.", icon: "paintbrush") {
                                SettingsSubpage(title: "Appearance") {
                                    appearanceCard
                                    SectionLabel(text: "Album covers")
                                    artworkCard
                                }
                            }
                            hubLink("Diagnostics", "Recent problems and a log file to send if something goes wrong.", icon: "stethoscope") {
                                SettingsSubpage(title: "Diagnostics") {
                                    troubleshootingCard
                                }
                            }
                        }

                        // About is not a page of its own. It sits at the bottom of the hub.
                        SectionLabel(text: "About")
                        aboutCard

                        if dev.workbenchOpen {
                            SectionLabel(text: "Workbench")
                            DevSection()
                                .padding(Theme.cardPadding)
                                .panel(radius: Theme.corner)
                        }
                    }
                    .padding(.horizontal, Theme.gutter)
                }
                .bottomContentInset()
                .background(PendingPageLink(tab: .settings))
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle(ShellTab.settings.title)
                .navigationBarTitleDisplayMode(.large)
            }
            .navigationViewStyle(.stack)
            .sheet(isPresented: $showTokenSignIn) {
                TokenSignInView()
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
    }

    /// A row on the Settings hub: its name and a plain line, with a chevron, that opens a page.
    private func hubLink<Destination: View>(_ title: String, _ detail: String, icon: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                    Text(detail)
                        .font(Theme.body(12))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(radius: Theme.corner)
        }
        .buttonStyle(RowPressStyle())
    }

    // MARK: - Account

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if (session.isSignedIn && session.verified != false) || YouTubeAuth.isSignedIn {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.accent)
                    Text("Signed in")
                        .font(Theme.body(15))
                        .foregroundColor(Theme.textPrimary)
                    Spacer(minLength: 0)
                }
                Text("Your playlists, library and history come from your YouTube Music account.")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Sign out") {
                    Task { await YouTubeAuth.signOut() }
                }
                .font(Theme.detail(13))
                .foregroundColor(Theme.accent)
            } else {
                Text("Not signed in")
                    .font(Theme.body(15))
                    .foregroundColor(Theme.textPrimary)
                Text("Searching and playing songs works without an account. Signing in adds your playlists, library and history.")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    showTokenSignIn = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 12))
                        Text("Sign in by pasting")
                            .font(Theme.detail(13))
                    }
                    .foregroundColor(Theme.accent)
                }
                .buttonStyle(.plain)
                Text("Copy the sign-in value from your browser and paste it here. Your password is never typed into this app.")
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    showSignIn = true
                } label: {
                    Text("Or sign in on the YouTube Music website")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    // MARK: - Playback

    private var playbackCard: some View {
        VStack(spacing: 0) {
            settingRow("Shuffle", "Play the songs in a random order.", value: player.shuffle ? "On" : "Off") {
                Toggle("", isOn: Binding(get: { player.shuffle }, set: { player.shuffle = $0 }))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Faster loading", "Asks every source at once and plays the first one that answers. Uses more data while a song starts.", value: ProviderPrefs.shared.fasterLoadingOn ? "On" : "Off") {
                Toggle("", isOn: $providers.fasterLoadingOn)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            divider
            settingRow("Upgrade quality automatically", "A few seconds into a streamed song, looks at every source and switches to a higher-quality one if there is one. Uses more data.", value: providers.autoUpgradeOn ? "On" : "Off") {
                Toggle("", isOn: $providers.autoUpgradeOn)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Skip sponsored segments", "Skips the off-topic music parts of YouTube songs that SponsorBlock's community has marked. Uses the network for each song.", value: sponsorBlockOn ? "On" : "Off") {
                Toggle("", isOn: $sponsorBlockOn)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Repeat", "Repeat the whole queue, one song, or not at all.", value: player.repeatMode.rawValue.capitalized) {
                Menu {
                    ForEach(repeatModes, id: \.rawValue) { mode in
                        Button(mode.rawValue.capitalized) { player.repeatMode = mode }
                    }
                } label: {
                    changeLabel
                }
            }
            divider
            settingRow("Spatial audio", "Widens the stereo image of streamed songs, as BitChord does. Takes effect from the next song. Local files are not widened yet.", value: app.spatialAudio ? "On" : "Off") {
                Toggle("", isOn: $app.spatialAudio)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Skip disliked songs", "When you dislike a song, play the next one straight away.") {
                Toggle("", isOn: $app.skipOnDislike)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Sleep timer", "Stop playing after a set time.", value: sleepDetail) {
                Menu {
                    Button("Off") { player.clearSleepTimer() }
                    ForEach([15, 30, 45, 60], id: \.self) { minutes in
                        Button("\(minutes) minutes") { player.setSleep(minutes: minutes) }
                    }
                    Button("End of this song") { player.setSleepEndOfTrack() }
                } label: {
                    changeLabel
                }
            }
            divider
            settingRow("Sound preset", "Adjusts the tone, for example to add more bass.", value: EqualizerPresets.preset(id: player.equalizerPresetID).name) {
                Menu {
                    ForEach(EqualizerPresets.all) { preset in
                        Button(preset.name) { player.equalizerPresetID = preset.id }
                    }
                } label: {
                    changeLabel
                }
            }
            divider
            settingRow("ReplayGain", "Stops quiet songs from sounding much quieter than loud ones.") {
                Toggle("", isOn: Binding(get: { player.replayGainEnabled }, set: { player.replayGainEnabled = $0 }))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Fade out when pausing", "Fades the sound out instead of stopping it abruptly, so there is no click.") {
                Toggle("", isOn: Binding(get: { player.fadeOnPause }, set: { player.fadeOnPause = $0 }))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Bit-perfect", "Plays the file as it was recorded, with no changes added.", value: player.bitPerfectMode ? "On" : "Off") {
                Toggle("", isOn: Binding(get: { player.bitPerfectMode }, set: { player.bitPerfectMode = $0 }))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
        }
        .padding(.vertical, 4)
        .panel(radius: Theme.corner)
    }

    // MARK: - Your music

    private var yourMusicCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("To add songs, copy them into the app's folder in the Files app (On My iPhone → Prism), then tap Look again. FLAC, ALAC, WAV, AIFF, CAF, MP3 and AAC all work.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 6)

            settingRow("Import songs", "Choose songs from the Files app to add here.") {
                Button("Choose…") { showImporter = true }
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.accent)
            }
            divider
            settingRow("Songs on this phone", "The songs the app can find on this phone.", value: Fmt.count(library.tracks.count, "song")) {
                Button(library.isScanning ? "Looking…" : "Look again") {
                    library.scan()
                }
                .font(Theme.detail(13))
                .foregroundColor(Theme.accent)
                .disabled(library.isScanning)
            }
            divider
            settingRow("Space used", "Room the songs take up on this phone.", value: Fmt.bytes(library.totalBytes)) {
                EmptyView()
            }
            divider
            settingRow("High-quality songs", "Songs recorded at a higher quality than CD.", value: Fmt.percent(library.hiResShare)) {
                EmptyView()
            }
            divider
            settingRow("Total length", "All your songs, played one after another.", value: Fmt.listening(library.totalDuration)) {
                EmptyView()
            }
            divider
            settingRow(
                "Saved for offline",
                "Songs saved to play without a connection.",
                value: downloads.tracks.isEmpty
                    ? "None"
                    : "\(Fmt.count(downloads.tracks.count, "song")) · \(Fmt.bytes(downloads.bytesOnDisk))"
            ) {
                EmptyView()
            }
        }
        .padding(.vertical, 4)
        .panel(radius: Theme.corner)
    }

    // MARK: - Appearance

    private var appearanceCard: some View {
        VStack(spacing: 0) {
            settingRow("Player style", "Classic is the squared player. Full screen fills the player with the cover. Apple Music is the player from BitChord, adjusted for this phone.", value: app.playerStyle.title) {
                Menu {
                    ForEach(PlayerStyle.allCases) { style in
                        Button(style.title) { app.playerStyle = style }
                    }
                } label: {
                    changeLabel
                }
            }
            divider
            settingRow("See-through panels", "Lets the album art show faintly through the panels. Turn off for solid panels that are lighter on the phone.") {
                Toggle("", isOn: $app.glassEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Colours from the album art", "Buttons and sliders take a colour from the cover. Turn off to keep the app's own colour.") {
                Toggle("", isOn: $app.coverAccentEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Blurred background", "The cover, blurred, behind the player. Turn off for a plain background that is lighter on the battery.") {
                Toggle("", isOn: $app.playerBackdropBlur)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Slow background motion", "The blurred background drifts slowly. This is experimental and uses more battery. ") {
                Toggle("", isOn: $app.playerBackdropMotion)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Large cover at the top", "Shows the cover large and sharp at the top of the player.") {
                Toggle("", isOn: $app.playerBackdropCover)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
            }
            divider
            settingRow("Start screen", "The tab the app opens on.", value: app.startTab.title) {
                Menu {
                    ForEach([ShellTab.home, .library, .search], id: \.rawValue) { tab in
                        Button(tab.title) { app.startTab = tab }
                    }
                } label: {
                    changeLabel
                }
            }
        }
        .padding(.vertical, 4)
        .panel(radius: Theme.corner)
    }

    // MARK: - Album covers

    private var artworkCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where album covers come from. If the chosen source has no cover for a song, the YouTube Music picture is used.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("Cover source", selection: $artworkSource) {
                ForEach(ArtworkSource.allCases) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(SegmentedPickerStyle())
            .onChange(of: artworkSource) { _ in
                StreamCache.shared.artworkSourceChanged()
            }

            Text("Cover quality. \(artworkQuality.detail) Covers already saved keep their size until they are cleared.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Picker("Cover quality", selection: $artworkQuality) {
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
        .padding(Theme.cardPadding)
        .panel(radius: Theme.corner)
    }

    // MARK: - Troubleshooting

    private var troubleshootingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = player.lastError {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Last playback problem")
                        .font(Theme.title(14))
                        .foregroundColor(Theme.textPrimary)
                    Text(error)
                        .font(Theme.mono(10))
                        .foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let stall = Trace.lastStall {
                Text("The app paused for a moment: \(stall)")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No pauses recorded.")
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textSecondary)
            }

            ForEach(Array(Trace.recent.prefix(6)), id: \.self) { line in
                Text(line)
                    .font(Theme.mono(10))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
            }

            Text("Share a log file")
                .font(Theme.title(14))
                .foregroundColor(Theme.textPrimary)
            Text("Makes a file of recent app activity you can send if something goes wrong.")
                .font(Theme.micro(10))
                .foregroundColor(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                do {
                    logFile = try Trace.exportFile(count: 300)
                    logError = nil
                    showLogShare = true
                } catch {
                    logError = "Could not write the log file: \(error.localizedDescription)"
                }
            } label: {
                Text("Share log file")
                    .font(Theme.detail(13))
                    .foregroundColor(Theme.accent)
            }
            .buttonStyle(.plain)
            if let logError {
                Text(logError)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .panel(radius: Theme.corner)
        .sheet(isPresented: $showLogShare) {
            if let logFile {
                ShareSheet(items: [logFile])
            }
        }
    }

    // MARK: - About

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Prism")
                .onLongPressGesture { dev.workbenchOpen.toggle() }
                .font(Theme.title(15))
                .foregroundColor(Theme.textPrimary)
            Text("A personal music player for the songs on your phone and for YouTube Music. It is built on Apple's audio engine, and its queue is adapted from BitChord.")
                .font(Theme.body(13))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Version 0.1 · build \(BuildInfo.push) · iOS 15 or later")
                .onLongPressGesture { dev.workbenchOpen.toggle() }
                .font(Theme.mono(10))
                .foregroundColor(Theme.textTertiary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .panel(radius: Theme.corner)
    }

    // MARK: - Helpers

    private var divider: some View {
        Divider().background(Theme.edge).padding(.horizontal, 12)
    }

    private var changeLabel: some View {
        Text("Change")
            .font(Theme.detail(13))
            .foregroundColor(Theme.accent)
    }

    private var sleepDetail: String {
        if player.sleepAtEndOfTrack { return "End of this song" }
        if let minutes = player.sleepRemainingMinutes { return "\(minutes) min left" }
        return "Off"
    }

    private var repeatModes: [LocalPlayer.RepeatMode] {
        LocalPlayer.RepeatMode.allCases
    }

    /// One setting: its name and a plain line about it on the left, the current value and the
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

/// One Settings page. It is pushed from the Settings hub, so the system navigation bar gives it the
/// back button, the swipe back, and an inline title, the same as every other pushed page in iOS.
private struct SettingsSubpage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        WithPerceptionTracking {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    content()
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }
            .bottomContentInset()
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    
        }
    }
}
