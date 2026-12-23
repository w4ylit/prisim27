import SwiftUI

/// Lyrics with the motion Apple Music uses, at Prism's own size and weight: one column,
/// the line being sung filled left to right, ad-libs stepped in under it, and everything
/// else stepped back until it is needed.
///
/// The sources only give a time for each line, not for each word, so the fill runs across
/// the line over the time until the next line. It is not word-by-word.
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
                .animation(.spring(response: 0.5, dampingFraction: 0.86), value: liveFocus)
            }
            // A half-line at the rim is the one genuinely ugly thing on this screen: the
            // panel's corner cuts it mid-glyph. Dissolving the last few points of the
            // column hides the cut instead of framing it — and it dissolves *only* the
            // column, so the record behind it stays as it was.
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
        let adLib = Self.isAdLib(line.text)

        return LyricSweep(
            text: line.text,
            progress: active ? sweepProgress(for: index) : 0,
            base: ink.secondary,
            fill: ink.primary
        )
            // One size and one weight for every line, as Prism's panel always had. Only the
            // light and the position change.
            .font(.system(size: 23 * DevOptions.shared.lyricScale, weight: .medium))
            .opacity(adLib ? opacity * 0.8 : opacity)
            .blur(radius: !active && distance >= 2 ? 1.2 : 0)
            .scaleEffect(active ? 1 : 0.972, anchor: .leading)
            .lineSpacing(2)
            // Ad-libs sit under the line they answer, a step in from the lyric's edge.
            .padding(.leading, adLib ? 16 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard line.isTimed else { return }
                onSeek(line.time)
            }
            .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    /// Ad-libs are the lines the singer sings over the lyric, written in brackets.
    private static func isAdLib(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return (trimmed.hasPrefix("(") && trimmed.hasSuffix(")"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
    }

    /// How far the line has been sung, from 0 to 1. A main line runs until the next main line
    /// starts (an ad-lib in the middle does not cut it short); the span is kept between one and
    /// eight seconds, so a line never sweeps in a blink or hangs for a whole verse.
    private func sweepProgress(for index: Int) -> CGFloat {
        let lines = document.lines
        let line = lines[index]
        let adLib = Self.isAdLib(line.text)
        var end = line.time + 4
        for next in lines[(index + 1)...] where next.isTimed {
            if adLib || !Self.isAdLib(next.text) {
                end = next.time
                break
            }
        }
        let span = min(max(end - line.time, 1), 8)
        let elapsed = player.currentTime - line.time
        return CGFloat(min(max(elapsed / span, 0), 1))
    }

    /// The rim dissolve, and the only thing at the rim: the text goes, the artwork behind
    /// it does not. The height comes from the workbench, because 44 points is a guess and
    /// this is a screen you have to look at to tune.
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

/// One line, with the part already sung in the strong colour and the rest in the quiet one.
/// The edge is feathered, so the fill reads as light crossing the words rather than a cut.
private struct LyricSweep: View {
    let text: String
    let progress: CGFloat
    let base: Color
    let fill: Color

    var body: some View {
        Text(text)
            .foregroundColor(base)
            .overlay(
                Text(text)
                    .foregroundColor(fill)
                    .mask(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
            )
    }

    /// Solid up to the edge, clear past it. The edge is scaled by the feather so that a line
    /// at 100 per cent is solid all the way to its last letter.
    private var stops: [Gradient.Stop] {
        let feather: CGFloat = 0.12
        let edge = min(max(progress, 0), 1) * (1 + feather)
        let solidUntil = min(max(edge - feather, 0), 1)
        let clearFrom = min(max(edge, 0), 1)
        return [
            Gradient.Stop(color: .black, location: 0),
            Gradient.Stop(color: .black, location: solidUntil),
            Gradient.Stop(color: .clear, location: clearFrom),
            Gradient.Stop(color: .clear, location: 1),
        ]
    }
}
