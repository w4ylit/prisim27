import SwiftUI

/// The lyric panel: line-timed, current line highlighted, everything else
/// falling away. Follow is driven by the focus index only — no frame clock, and
/// no dependence on a measured viewport height, which is what used to silently
/// stop the scrolling.
struct LyricsPanelView: View {
    let document: LyricsDocument
    let focusIndex: Int?
    /// The artwork's accent, so the current line belongs to the record rather
    /// than to the app. Crest tints the whole lyric sheet this way.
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
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(document.lines.enumerated()), id: \.element.id) { index, line in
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
        // Three tiers, not two: the line being sung, the lines already gone, and
        // the ones still coming. Upcoming lines stay readable — a lyric sheet you
        // cannot read ahead in is a lyric sheet you stop opening.
        let color: Color = active ? Theme.textPrimary : (past ? Theme.textTertiary : Theme.textSecondary.opacity(0.82))
        return Text(line.text)
            .font(.system(size: active ? 19 : 17, weight: active ? .bold : .semibold))
            .foregroundColor(color)
            .blur(radius: active ? 0 : 0.3)
            .shadow(color: active ? tint.opacity(0.45) : .clear, radius: 12)
            .scaleEffect(active ? 1 : 0.985, anchor: .leading)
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
