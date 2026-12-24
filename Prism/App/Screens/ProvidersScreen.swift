import SwiftUI

/// Settings › Providers: where songs are looked for, and which of those places may be asked.
///
/// Modelled on BitChord's Sources screen. Each source has a switch, except YouTube Music, which
/// is the last resort and cannot be turned off, as in BitChord. JioSaavn asks before it is turned
/// on, because its versions of songs can differ. Add-ons are tried first, in the order shown, and
/// the arrows change that order.
struct ProvidersScreen: View {
    @Environment(\.presentationMode) private var presentation
    @ObservedObject private var prefs = ProviderPrefs.shared
    @ObservedObject private var store = AddonStore.shared
    @State private var confirmingJioSaavn = false
    @State private var refreshing = false
    @State private var refreshNote: String?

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

                Text("Sources")
                    .font(Theme.display(28))
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: Theme.sectionGap) {
                    Text("A song is looked for in this order, from top to bottom. A place that is off is skipped.")
                        .font(Theme.body(13))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    SectionLabel(text: "Data saver")
                    card {
                        switchRow(
                            title: "Data saver",
                            detail: "Uses only JioSaavn and YouTube Music, and skips your add-ons. Less is fetched from the other sources.",
                            isOn: Binding(get: { prefs.dataSaverOn }, set: { prefs.dataSaverOn = $0 })
                        )
                    }

                    HStack(alignment: .center, spacing: 10) {
                        SectionLabel(text: "Add-ons")
                        Spacer(minLength: 0)
                        Button(refreshing ? "Refreshing…" : "Refresh all") { refreshAddons() }
                            .font(Theme.detail(13))
                            .foregroundColor(Theme.accent)
                            .disabled(refreshing || store.addons.isEmpty)
                    }
                    if let refreshNote {
                        Text(refreshNote)
                            .font(Theme.micro(10))
                            .foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    addonsCard
                    AddonSettingsPanel(showsList: false)

                    SectionLabel(text: "JioSaavn")
                    card {
                        switchRow(
                            title: "Use JioSaavn",
                            detail: "A separate catalogue with its own recordings. A match can be a different version of the song.",
                            isOn: Binding(
                                get: { prefs.jioSaavnOn },
                                set: { on in
                                    if on {
                                        confirmingJioSaavn = true
                                    } else {
                                        prefs.jioSaavnOn = false
                                    }
                                }
                            )
                        )
                    }

                    SectionLabel(text: "YouTube Music")
                    card {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Always on")
                                .font(Theme.title(15))
                                .foregroundColor(Theme.textPrimary)
                            Text("The last place a song is looked for, and the one that plays when nothing else has it.")
                                .font(Theme.body(12))
                                .foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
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
        .alert(isPresented: $confirmingJioSaavn) {
            Alert(
                title: Text("Turn on JioSaavn?"),
                message: Text("JioSaavn is a separate catalogue. The version it finds may not be the one you expected."),
                primaryButton: .default(Text("Turn on")) { prefs.jioSaavnOn = true },
                secondaryButton: .cancel()
            )
        }
    }

    // MARK: - Add-ons

    @ViewBuilder
    private var addonsCard: some View {
        if store.addons.isEmpty {
            card {
                Text("No add-ons yet. Add one below.")
                    .font(Theme.body(12))
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            card {
                ForEach(Array(store.addons.enumerated()), id: \.element.id) { index, addon in
                    VStack(alignment: .leading, spacing: Theme.itemGap) {
                        if index > 0 {
                            Divider().background(Theme.edge)
                        }
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(addon.name)
                                    .font(Theme.title(15))
                                    .foregroundColor(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(AddonClient.redact(addon.base))
                                    .font(Theme.micro(10))
                                    .foregroundColor(Theme.textTertiary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            orderButton("chevron.up", label: "Move \(addon.name) up", enabled: index > 0) {
                                move(addon.base, by: -1)
                            }
                            orderButton("chevron.down", label: "Move \(addon.name) down", enabled: index < store.addons.count - 1) {
                                move(addon.base, by: 1)
                            }
                            Toggle("", isOn: Binding(
                                get: { prefs.isAddonOn(addon.base) },
                                set: { prefs.setAddon(addon.base, on: $0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                            .accessibilityLabel("Use \(addon.name)")
                        }
                    }
                }
            }
        }
    }

    private func orderButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(enabled ? Theme.textSecondary : Theme.textTertiary.opacity(0.4))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressShrinkStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// Asks every add-on again, the same as the Settings panel does, and says how many answered.
    private func refreshAddons() {
        refreshing = true
        refreshNote = nil
        Task {
            let states = await StreamCache.shared.refreshAddonManifests()
            let ready = states.values.filter { $0 == "Ready" }.count
            let silent = states.count - ready
            refreshNote = silent == 0
                ? "All \(states.count) add-on\(states.count == 1 ? "" : "s") ready."
                : "\(ready) of \(states.count) ready. \(silent) not answering."
            refreshing = false
        }
    }

    private func move(_ base: String, by step: Int) {
        var bases = store.addons.map { $0.base }
        guard let index = bases.firstIndex(of: base) else { return }
        let target = index + step
        guard bases.indices.contains(target) else { return }
        bases.swapAt(index, target)
        store.reorder(bases)
    }

    // MARK: - Pieces

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.itemGap) {
            content()
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(radius: Theme.corner)
    }

    private func switchRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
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
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(SwitchToggleStyle(tint: Theme.accent))
                .accessibilityLabel(title)
        }
    }
}
