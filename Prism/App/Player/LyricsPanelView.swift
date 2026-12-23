import SwiftUI

/// Lyrics in one column, in one of two styles chosen in Settings or from the pen:
///
/// - Plain: the panel as it has always been. The line being sung is at full strength and
///   everything else is stepped back.
/// - Apple Music: the sung part of the current line is filled in, ad-libs step in under the
///   line they answer, and distant lines soften. The sources only give a time per line, so the
///   fill runs across the line over the time until the next one, not word by word.
///
/// Both use the same type size. Follow is driven by the focus index only, with no frame clock.
struct LyricsPanelView: View {
    let document: LyricsDocument
    let focusIndex: Int?
    /// The artwork's accent, so the current line belongs to the record rather than to the app.
    var tint: Color = Theme.accent
    let onSeek: (TimeInterval) -> Void

    @State private var browsingUntil: Date?
    @State private var optionsOpen = false

    /// Time is published by the clock, not by the player, so this view subscribes to the clock
    /// itself. Reading `tick` without observing the object creates no dependency at all.
    @ObservedObject private var clock = PlaybackClock.shared
    @ObservedObject private var dev = DevOptions.shared
    @ObservedObject private var prefs = LyricsPrefs.shared
    /// The record's ink, so a pastel sleeve gets dark lyrics instead of white ones.
    @Environment(\.playerInk) private var ink
    @EnvironmentObject private var player: LocalPlayer

    /// The line being sung, recomputed here from elapsed time rather than trusted from a parent
    /// that no longer re-renders on every tick.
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
        // Time is published by the clock now, not by the player. Reading the tick here is what
        // makes the highlighted line advance instead of sticking.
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
                // One curve for the whole column: lines rise and fade together. Apple Music
                // uses a spring, which settles the way its lines do.
                .animation(
                    prefs.style == .apple
                        ? .spring(response: 0.5, dampingFraction: 0.86)
                        : .easeOut(duration: 0.3),
                    value: liveFocus
                )
            }
            // A half-line at the rim is the one genuinely ugly thing on this screen: the panel's
            // corner cuts it mid-glyph. Dissolving the last few points of the column hides the
            // cut, and only the column, so the record behind it stays as it was.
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
        .overlay(alignment: .topTrailing) {
            penButton
                .padding(.top, penTop)
        }
        .overlay(alignment: .top) {
            if optionsOpen {
                LyricsOptionsBar()
                    .padding(.top, 40)
                    .transition(.move(edge: .top).combined(with: .opacity))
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

    /// Where the pen's top sits so its centre is on the first lyric line's centre. The column
    /// starts with a 40-point spacer and an 18-point gap (see the VStack above), and a line is
    /// about 1.2 times its type size tall. The pen is 34 points, so its top is the line's centre
    /// less half of that.
    private var penTop: CGFloat {
        let size = prefs.size.points * CGFloat(dev.lyricScale)
        let lineHeight = size * 1.2
        return 40 + 18 + lineHeight / 2 - 17
    }

    /// The pen at the top of the panel: a plain white glyph, no circle and no translucent
    /// backing. It opens the options bar, which drops below it without blurring the lines.
    private var penButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                optionsOpen.toggle()
            }
        } label: {
            Image(systemName: "pencil")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityLabel(optionsOpen ? "Close lyric options" : "Lyric options")
    }

    @ViewBuilder
    private func row(line: LyricLine, index: Int) -> some View {
        switch prefs.style {
        case .plain:
            plainRow(line: line, index: index)
        case .apple:
            appleRow(line: line, index: index)
        }
    }

    /// The panel as it has always been: the current line lifted by light, a touch of scale.
    private func plainRow(line: LyricLine, index: Int) -> some View {
        let active = index == liveFocus
        let distance = abs(index - (liveFocus ?? 0))
        let opacity: Double = active ? 1 : (distance == 1 ? 0.55 : (distance == 2 ? 0.38 : 0.24))

        return Text(line.text)
            .font(.system(
                size: prefs.size.points * CGFloat(dev.lyricScale),
                weight: (active && dev.boldCurrent) ? .bold : .semibold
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

    /// The Apple Music look: the sung part filled, ad-libs indented, distant lines softened. One
    /// size and one weight for every line; only the light and the position change.
    private func appleRow(line: LyricLine, index: Int) -> some View {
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
            .font(.system(size: prefs.size.points * CGFloat(dev.lyricScale), weight: .medium))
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
    /// starts (an ad-lib in the middle does not cut it short). The span is kept between one and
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

    /// The rim dissolve, and the only thing at the rim: the text goes, the artwork behind it does
    /// not. The height comes from the workbench, because this is a screen you tune by looking.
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

    /// Solid up to the edge, clear past it. The edge is scaled by the feather so that a line at
    /// 100 per cent is solid all the way to its last letter.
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
