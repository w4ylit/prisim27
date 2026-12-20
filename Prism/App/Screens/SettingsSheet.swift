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
                    looksCard
                    allSettings
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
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
