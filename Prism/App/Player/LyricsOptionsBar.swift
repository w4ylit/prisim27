import SwiftUI
import Perception

/// The bar the pen opens above the lines: where the lyrics come from, how big they are, and how
/// they move. Its background blurs the lines behind it; the choices on top stay sharp, and the
/// change shows on the lines straight away.
struct LyricsOptionsBar: View {
    @ObservedObject private var prefs = LyricsPrefs.shared
    @ObservedObject private var dev = DevOptions.shared
    @ObservedObject private var race = LyricsRace.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 10) {
                group("Source") {
                    OptionChips(
                        options: OnlineLyricsProvider.allCases,
                        selected: prefs.provider,
                        title: { $0.title },
                        // Checked for this song and not there: greyed out, and not chosen.
                        isUnavailable: { race.checked[$0] == false }
                    ) { choice in
                        prefs.provider = choice
                        // The file is the same, but the lines may come from a different place.
                        player.reloadLyrics()
                    }
                }
                group("Style") {
                    OptionChips(options: LyricsStyle.allCases, selected: prefs.style, title: { $0.title }) { style in
                        prefs.style = style
                    }
                }
                group("Size") {
                    OptionChips(options: LyricsSize.allCases, selected: prefs.size, title: { $0.title }) { size in
                        prefs.size = size
                    }
                }
                group("Current line") {
                    Button {
                        dev.showCurrentLine.toggle()
                    } label: {
                        Text(dev.showCurrentLine ? "Shown above pill" : "Hidden")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(dev.showCurrentLine ? .black : .white)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(
                                Capsule().fill(dev.showCurrentLine ? Color.white : Color.white.opacity(0.14))
                            )
                    }
                    .buttonStyle(PressShrinkStyle())
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The bar blurs the lines behind it. Only the background is blurred: the controls on
            // top of it are drawn after, so they stay sharp.
            // The same translucent pill as the artists list on an album: material, a hairline, no tint.
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(player.coverAccent.opacity(dev.pillCover * 0.5))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    
        }
    }

    private func group<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(Theme.micro(8))
                .letterSpacing(1)
                .foregroundColor(.white.opacity(0.55))
            content()
        }
    }
}

/// A row of choices as small capsules: the chosen one is white, the rest quiet.
private struct OptionChips<Option: Identifiable & Hashable>: View {
    let options: [Option]
    let selected: Option
    let title: (Option) -> String
    var isUnavailable: (Option) -> Bool = { _ in false }
    let pick: (Option) -> Void

    init(
        options: [Option],
        selected: Option,
        title: @escaping (Option) -> String,
        isUnavailable: @escaping (Option) -> Bool = { _ in false },
        pick: @escaping (Option) -> Void
    ) {
        self.options = options
        self.selected = selected
        self.title = title
        self.isUnavailable = isUnavailable
        self.pick = pick
    }

    var body: some View {
        WithPerceptionTracking {
            HStack(spacing: 6) {
                ForEach(options) { option in
                    let unavailable = isUnavailable(option)
                    Button {
                        pick(option)
                    } label: {
                        Text(title(option))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(option == selected ? .black : .white)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(
                                Capsule().fill(option == selected ? Color.white : Color.white.opacity(0.14))
                            )
                            .opacity(unavailable ? 0.3 : 1)
                    }
                    .buttonStyle(PressShrinkStyle())
                    .disabled(unavailable)
                }
            }
    
        }
    }
}
