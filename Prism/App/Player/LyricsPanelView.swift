import SwiftUI

/// Lyrics the way Apple Music draws them: one column, large bold lines, the line
/// being sung at full strength and everything else stepped back until it is
/// needed.
///
/// Follow is driven by the focus index only — no frame clock, and no dependence on
/// a measured viewport height, which is what used to silently stop the scrolling.
struct LyricsPanelView: View {
    let document: LyricsDocument
    let focusIndex: Int?
    /// The artwork's accent, so the current line belongs to the record rather
    /// than to the app.
    var tint: Color = Theme.accent
    let onSeek: (TimeInterval) -> Void

    @State private var browsingUntil: Date?

    private var isBrowsing: Bool {
        guard let until = browsingUntil else { return false }
        return until > Date()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    Color.clear.frame(height: 40)
                    ForEach(Array(document.lines.enumerated()), id: \.element.id) { index, line in
                        row(line: line, index: index)
                            .id(index)
                    }
                    Color.clear.frame(height: 120)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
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

    /// Three weights, and only three: the line being sung, the lines already sung
    /// (dimmer, so the eye is not pulled back), and the ones coming (readable —
    /// a sheet you cannot read ahead in is one you stop opening).
    ///
    /// A word-timed document gets the karaoke fill: the current line lights up
    /// from left to right as it is sung.
    private func row(line: LyricLine, index: Int) -> some View {
        let active = index == focusIndex
        let past = (focusIndex ?? -1) > index
        let size: CGFloat = active ? 26 : 23

        return Text(line.text)
            .font(.system(size: size, weight: active ? .bold : .semibold))
            .foregroundColor(active
                             ? Theme.textPrimary
                             : (past ? Theme.textTertiary.opacity(0.75) : Theme.textSecondary.opacity(0.85)))
            .lineSpacing(2)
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
            withAnimation(.timingCurve(0.41, 0.0, 0.12, 0.99, duration: 0.45)) {
                proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.36))
            }
        } else {
            proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.36))
        }
    }
}
