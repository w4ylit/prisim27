import SwiftUI

/// The lab's lyrics view — full screen, line-timed, exactly the behaviour the
/// brief mandates: follow driven by the focus index only (no frame clock, no
/// measured viewport), a manual scroll holds follow for four seconds with a
/// resume chip, and taps on timed lines seek the transport. Same behaviour
/// contract as the shipping `LyricsPanelView`; this is the lab's own
/// implementation.
struct LabLyricsView: View {
    @ObservedObject var player: LabPlayer
    @ObservedObject var document: LyricLabDocument

    var body: some View {
        ZStack {
            LabBackground()
            VStack(alignment: .leading, spacing: 0) {
                if let track = player.current {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(Theme.title(14))
                            .foregroundColor(Theme.textPrimary)
                            .lineLimit(1)
                        Text(track.artistKey)
                            .font(Theme.body(12))
                            .foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                }

                if !document.displayLines.isEmpty {
                    LabLyricsPanel(
                        lines: document.displayLines,
                        focusIndex: labFocusLineIndex(player: player, document: document),
                        onSeek: { player.seek(to: $0) }
                    )
                    .padding(.horizontal, 20)
                } else {
                    emptyState
                }
            }
            .padding(.bottom, 12)
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Mirrors the shipping screen's empty state: same tone, same recipe.
    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 26))
                .foregroundColor(Theme.textTertiary)
            Text("No lyrics loaded")
                .font(Theme.title(15))
                .foregroundColor(Theme.textSecondary)
            Text("Import lyrics from the clipboard or load the sample in the editor, then stamp lines against the transport.")
                .font(Theme.body(12))
                .foregroundColor(Theme.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 32)
    }
}

/// The shared lab background: the fallback palette, the same gradient recipe
/// the shipping lyrics screen uses.
struct LabBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                LocalPlayer.fallbackPalette[0].opacity(0.55),
                LocalPlayer.fallbackPalette[1].opacity(0.75),
                Theme.background,
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(Color.black.opacity(0.25))
        .ignoresSafeArea()
    }
}

/// The follow engine: current line bold, past lines dim, future lines dimmer
/// and slightly blurred; browsing (manual scroll) holds follow for four
/// seconds and offers a resume chip. Mirrors the shipping panel's proven
/// behaviour — it is the interaction the brief mandates.
struct LabLyricsPanel: View {
    let lines: [LyricLine]
    let focusIndex: Int?
    let onSeek: (TimeInterval) -> Void

    @State private var browsingUntil: Date?

    private var isBrowsing: Bool {
        guard let until = browsingUntil else { return false }
        return until > Date()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        row(line: line, index: index)
                            .id(index)
                    }
                    Color.clear.frame(height: 60)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { _ in
                        // Hold the follow for a few seconds after a manual scroll.
                        browsingUntil = Date().addingTimeInterval(4)
                    }
            )
            .onAppear { scrollToFocus(proxy, animated: false) }
            .onChange(of: focusIndex) { _ in
                guard !isBrowsing else { return }
                scrollToFocus(proxy, animated: true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isBrowsing {
                Button(action: {
                    browsingUntil = nil
                }) {
                    Text("RESUME")
                        .font(Theme.micro(9))
                        .tracking(1)
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .panel(radius: 8, fill: Theme.panel)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 4)
                .padding(.bottom, 2)
            }
        }
    }

    private func row(line: LyricLine, index: Int) -> some View {
        let active = index == focusIndex
        let past = (focusIndex ?? -1) > index
        return Text(line.text)
            .font(.system(size: 17, weight: active ? .bold : .semibold))
            .foregroundColor(
                active ? Theme.textPrimary : (past ? Theme.textSecondary : Theme.textTertiary)
            )
            .blur(radius: active ? 0 : 0.4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard line.isTimed else { return }
                onSeek(line.time)
            }
            .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    private func scrollToFocus(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let index = focusIndex else { return }
        if animated {
            withAnimation(.timingCurve(0.41, 0.0, 0.12, 0.99, duration: 0.4)) {
                proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.34))
            }
        } else {
            proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.34))
        }
    }
}
