import SwiftUI
import UIKit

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

    /// Time is published by the clock, not by the player, so this view subscribes to
    /// the clock itself. Reading `tick` without observing the object creates no
    /// dependency at all — which is why the highlight only moved when something else
    /// happened to redraw the screen, like changing the volume.
    @ObservedObject private var clock = PlaybackClock.shared
    @ObservedObject private var dev = DevOptions.shared
    /// The record's ink, so a pastel sleeve gets dark lyrics instead of white ones.
    @Environment(\.playerInk) private var ink
    @EnvironmentObject private var player: LocalPlayer

    /// The line being sung, recomputed here from elapsed time rather than trusted from
    /// a parent that no longer re-renders on every tick.
    private var liveFocus: Int? {
        guard document.lines.contains(where: { $0.isTimed }) else { return focusIndex }
        let now = player.currentTime
        var index: Int?
        for (offset, line) in document.lines.enumerated() where line.isTimed && line.time <= now {
            index = offset
        }
        return index ?? focusIndex
    }

    private var isBrowsing: Bool {
        guard let until = browsingUntil else { return false }
        return until > Date()
    }

    var body: some View {
        // Time is published by the clock now, not by the player. Reading the tick here
        // is what makes the highlighted line advance instead of sticking.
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
                // One curve for the whole column: lines rise and fade together
                // instead of each one animating on its own beat.
                .animation(.easeOut(duration: 0.3), value: liveFocus)
            }
            // A half-line at the rim is the one genuinely ugly thing on this screen: the
            // panel's corner cuts it mid-glyph. Dissolving the last few points hides the
            // cut instead of framing it.
            .mask(edgeFade)
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { _ in
                        // Hold the follow for a few seconds after a manual scroll.
                        browsingUntil = Date().addingTimeInterval(4)
                    }
            )
            .onAppear { scrollToFocus(proxy, animated: false) }
            .onChange(of: liveFocus) { _ in
                guard !isBrowsing else { return }
                scrollToFocus(proxy, animated: true)
            }
        }
        // Frost over the same edges, so what is left of a clipped line is soft. Static
        // material, not a `.blur` on the scrolling column: one composited pass instead of
        // one per frame.
        .overlay(alignment: .top) { edgeBlurBand(edge: .top) }
        .overlay(alignment: .bottom) { edgeBlurBand(edge: .bottom) }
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

    /// Every line the same size, and only one of them brought forward.
    ///
    /// BitChord keeps a flat sheet and moves weight, never size; Mornye fades by
    /// distance so the eye has somewhere to rest either side of the line being
    /// sung. Both together, which is the honest version of "the same, except the
    /// current one": identical type, and the current line lifted by light, a
    /// touch of scale and a soft glow from the artwork's own colour.
    private func row(line: LyricLine, index: Int) -> some View {
        let active = index == liveFocus
        let distance = abs(index - (liveFocus ?? 0))
        let opacity: Double = active ? 1 : (distance == 1 ? 0.55 : (distance == 2 ? 0.38 : 0.24))

        return Text(line.text)
            .font(.system(
                size: 23 * DevOptions.shared.lyricScale,
                weight: (active && DevOptions.shared.boldCurrent) ? .bold : .semibold
            ))
            .foregroundColor(active ? ink.primary : ink.secondary)
            .opacity(opacity)
            .scaleEffect(active ? 1 : 0.972, anchor: .leading)
            .lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard line.isTimed else { return }
                onSeek(line.time)
            }
            .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    /// The rim dissolve. Both heights come from the workbench, because 44 points of fade
    /// is a guess and this is a screen you have to look at to tune.
    private var edgeFade: some View {
        let height = max(0.001, CGFloat(dev.lyricsEdgeFade))
        return VStack(spacing: 0) {
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
            Rectangle().fill(Color.black)
            LinearGradient(
                colors: [Color.black, Color.black.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: height)
        }
    }

    @ViewBuilder
    private func edgeBlurBand(edge: VerticalEdge) -> some View {
        let radius = dev.lyricsEdgeBlur
        if radius > 0.5 {
            EdgeBlur(style: blurStyle(for: radius))
                .frame(height: max(CGFloat(dev.lyricsEdgeFade), CGFloat(radius) * 3))
                // Strong at the rim, gone by the time the first whole line starts.
                .mask(
                    LinearGradient(
                        colors: edge == .top
                            ? [Color.black.opacity(0.9), Color.black.opacity(0)]
                            : [Color.black.opacity(0), Color.black.opacity(0.9)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .allowsHitTesting(false)
        }
    }

    /// Materials have no radius of their own, so the knob picks the nearest weight.
    private func blurStyle(for radius: Double) -> UIBlurEffect.Style {
        if radius < 6 { return .systemUltraThinMaterial }
        if radius < 13 { return .systemThinMaterial }
        return .systemMaterial
    }

    private func scrollToFocus(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let index = liveFocus else { return }
        if animated {
            withAnimation(.timingCurve(0.41, 0.0, 0.12, 0.99, duration: 0.45)) {
                proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.36))
            }
        } else {
            proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.36))
        }
    }
}

/// A material over a band of the pane, so a clipped line is soft rather than cut.
///
/// `UIVisualEffectView` blurs whatever is drawn behind it in the window, which is the only
/// way to blur live content without a snapshot.
private struct EdgeBlur: UIViewRepresentable {
    let style: UIBlurEffect.Style

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: style))
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: style)
    }
}
