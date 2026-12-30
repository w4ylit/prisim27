import SwiftUI
import Perception

/// The settings key at the top of every screen. The quick sheet: the account, the few things people
/// change while listening, the listening numbers, and the full Settings page below them.
struct SettingsSheet: View {
    @Environment(\.presentationMode) private var presentation
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared
    @ObservedObject private var session = YouTubeSession.shared
    @ObservedObject private var providers = ProviderPrefs.shared
    @ObservedObject private var log = PlayLog.shared
    @State private var showSignIn = false
    @State private var showFullSettings = false

    var body: some View {
        WithPerceptionTracking {
            NavigationView {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        accountCard
                        quickCard
                        listeningLink
                        fullSettingsButton
                    }
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 8)
                }
                .bottomContentInset(breath: 20)
                .background(Theme.background.ignoresSafeArea())
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { presentation.wrappedValue.dismiss() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                    }
                }
                .sheet(isPresented: $showSignIn) {
                    SignInView()
                }
                .sheet(isPresented: $showFullSettings) {
                    SettingsScreen()
                }
            }
            .navigationViewStyle(.stack)
    
        }
    }

    // MARK: - Account

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Theme.panel)
                    .frame(width: 44, height: 44)
                    .overlay(
                        Text(initial)
                            .font(Theme.title(17))
                            .foregroundColor(Theme.textPrimary)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.isSignedIn ? (session.accountLabel ?? "YouTube Music") : "Not signed in")
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)
                    Text(session.isSignedIn
                         ? "Your playlists, library and history come from this account."
                         : "Sign in to add your playlists, library and history.")
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if session.isSignedIn {
                Button("Sign out") {
                    Task { await YouTubeAuth.signOut() }
                }
                .font(Theme.detail(13))
                .foregroundColor(Theme.accent)
            } else {
                Button("Add account") {
                    showSignIn = true
                }
                .font(Theme.detail(13))
                .foregroundColor(Theme.accent)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    private var initial: String {
        String((session.accountLabel ?? "Y").prefix(1)).uppercased()
    }

    // MARK: - Quick settings

    private var quickCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            quickRow("Shuffle", "Play the songs in a random order.", isOn: Binding(
                get: { player.shuffle },
                set: { player.shuffle = $0 }
            ))
            quickRow("Faster loading", "Asks every source at once and plays the first one that answers.", isOn: $providers.fasterLoadingOn)
            quickRow("Upgrade quality automatically", "Switches a streamed song to a higher-quality source. Uses more data.", isOn: $providers.autoUpgradeOn)
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    private func quickRow(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.title(15))
                    .foregroundColor(Theme.textPrimary)
                Text(detail)
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
        }
    }

    // MARK: - Pages

    /// The Listening page: the recap and the chips, pushed as a page within this sheet.
    private var listeningLink: some View {
        NavigationLink(destination: ListeningScreen()) {
            linkRow(
                icon: "chart.bar.xaxis",
                title: "Listening",
                detail: log.events.isEmpty
                    ? "The numbers, once something has played"
                    : Fmt.listening(log.summary().totalSeconds) + " · " + Fmt.count(log.events.count, "play")
            )
        }
        .buttonStyle(.plain)
    }

    /// The whole Settings page, opened over this sheet.
    private var fullSettingsButton: some View {
        Button {
            showFullSettings = true
        } label: {
            linkRow(
                icon: "slider.horizontal.3",
                title: "All settings",
                detail: "Playback, sources, lyrics, appearance and more."
            )
        }
        .buttonStyle(.plain)
    }

    private func linkRow(icon: String, title: String, detail: String) -> some View {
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
                    .font(Theme.micro(10))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(2)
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
}
