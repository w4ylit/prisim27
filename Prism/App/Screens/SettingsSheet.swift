import SwiftUI

/// The circle at the top of every screen.
///
/// The owner's note: the reference app puts a small settings key on the top of the home screen,
/// and that is where a stats page belongs. This is that key's sheet — the few looks people
/// actually change while listening, the way into the numbers, and a door to the full Settings
/// tab for everything else.
struct SettingsSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.presentationMode) private var presentation
    @ObservedObject private var log = PlayLog.shared

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    listeningCard
                    accentCard
                    looksCard
                    allSettings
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
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - The numbers

    private var listeningCard: some View {
        NavigationLink(destination: StatsScreen()) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your listening")
                        .font(Theme.title(15))
                        .foregroundColor(Theme.textPrimary)
                    Text(log.events.isEmpty
                         ? "The month's rewind, once something has played"
                         : Fmt.listening(log.summary().totalSeconds) + " · " + Fmt.count(log.events.count, "play"))
                        .font(Theme.micro(10))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(13)
            .panel(radius: Theme.corner)
        }
        .buttonStyle(.plain)
    }

    // MARK: - The accent

    /// Lily's "make it yours", reduced to the part that changes the whole app at a glance:
    /// one colour, picked from nine, and everything that was the app's red follows it.
    private var accentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Accent")
                .font(Theme.micro(9))
                .tracking(0.9)
                .foregroundColor(Theme.textTertiary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Theme.accentChoices, id: \.name) { choice in
                        let selected = app.accentName == choice.name
                        Button {
                            app.accentName = choice.name
                        } label: {
                            Circle()
                                .fill(Color(themeHex: choice.hex))
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            selected ? Theme.textPrimary : Color.clear,
                                            lineWidth: 2
                                        )
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                                )
                                .accessibilityLabel(choice.name)
                        }
                        .buttonStyle(PressShrinkStyle())
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .panel(radius: Theme.corner)
    }

    // MARK: - Looks

    /// The three switches that change what the app looks like while it plays. The full
    /// Settings tab has the rest; these are the ones worth a tap away from the player.
    private var looksCard: some View {
        VStack(spacing: 0) {
            toggle(
                "Translucent surfaces",
                "Glass panels instead of solid fills",
                Binding(get: { app.glassEnabled }, set: { app.glassEnabled = $0 })
            )
            Divider().background(Theme.edge)
            toggle(
                "Colour from the cover",
                "Buttons and accents follow the artwork",
                Binding(get: { app.coverAccentEnabled }, set: { app.coverAccentEnabled = $0 })
            )
            Divider().background(Theme.edge)
            toggle(
                "Blurred player backdrop",
                "The sleeve behind the player",
                Binding(get: { app.playerBackdropBlur }, set: { app.playerBackdropBlur = $0 })
            )
            Divider().background(Theme.edge)
            // The fallback: one switch, the plainest version of the app. It clears the four
            // above rather than sitting beside them, so there is no state where "plain" and
            // "blurred" are both true.
            toggle(
                "Plain player",
                "Solid, still and cheap — no glass, no blur, no artwork colours",
                Binding(get: { app.plainLook }, set: { app.plainLook = $0 })
            )
        }
        .padding(.horizontal, 13)
        .panel(radius: Theme.corner)
    }

    private func toggle(_ title: String, _ detail: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.body(13))
                    .foregroundColor(Theme.textPrimary)
                Text(detail)
                    .font(Theme.micro(9))
                    .foregroundColor(Theme.textTertiary)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
        .padding(.vertical, 9)
    }

    // MARK: - The rest

    private var allSettings: some View {
        Button {
            presentation.wrappedValue.dismiss()
            app.selectedTab = .settings
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold))
                Text("All settings")
                    .font(Theme.body(13))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.textTertiary)
            }
            .foregroundColor(Theme.textPrimary)
            .padding(13)
            .panel(radius: Theme.corner)
        }
        .buttonStyle(.plain)
    }
}
