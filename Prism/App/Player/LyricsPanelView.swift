import SwiftUI
import Perception

/// Lyrics in one column, in one of two styles chosen in Settings or from the pen:
///
/// - Plain: the panel as it has always been. The line being sung is at full strength and
///   everything else is stepped back.
/// - Apple Music: the motion (the wave, the bounce, ad-libs stepping in under their line, and
///   distant lines softening and blurring). Only word-synced lyrics are painted word by word; a
///   line-synced line is lit as a whole when it is sung.
///
/// Plain refuses word timings: it shows the same lines at their line times, so a word-synced
/// source still reads as line-synced.
///
/// Both use the same type size. Follow is driven by the focus index only, with no frame clock.
/// The pen that opens the lyric options. A plain glyph, no circle and no backing, placed in the
/// sheet's title row so it sits on the same line as "Lyrics".
struct LyricsPenButton: View {
    @Binding var open: Bool

    var body: some View {
        WithPerceptionTracking {
            Button {
                withAnimation(Motion.quick) {
                    open.toggle()
                }
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressShrinkStyle())
            .accessibilityLabel(open ? "Close lyric options" : "Lyric options")
    
        }
    }
}

struct LyricsPanelView: View {
    let document: LyricsDocument
    let focusIndex: Int?
    /// The artwork's accent, so the current line belongs to the record rather than to the app.
    var tint: Color = Theme.accent
    let onSeek: (TimeInterval) -> Void

    @State private var browsingUntil: Date?
    /// Apple style: a focus change is measured in two steps. Before the list moves, every line's
    /// position is read (`measuring` turns the readers on, for that moment only); the list then
    /// jumps, and the lines are read again.
    @State private var flipPhase: FlipPhase = .idle
    @State private var measuring = false
    @State private var flipBefore: [Int: CGFloat] = [:]
    /// Apple style: each line's current displacement, which springs back to rest after its delay.
    @State private var flips: [Int: CGFloat] = [:]
    static let scrollSpace = "lyricsScroll"
    /// Owned by the sheet: the pen sits in the sheet's title row, beside "Lyrics".
    @Binding var optionsOpen: Bool

    @ObservedObject private var dev = DevOptions.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var prefs = LyricsPrefs.shared
    /// The record's ink, so a pastel sleeve gets dark lyrics instead of white ones.
    @Environment(\.playerInk) private var ink
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    /// The line being sung. Set by `LyricFocusWatcher` when it changes, so the list redraws when
    /// the line does and not on every clock tick.
    @State private var focus: Int?
    private var liveFocus: Int? { focus }

    /// The line that is painted as the current one. It follows `focus` only once the new line's
    /// jump has settled, so the line is not highlighted before it has moved.
    @State private var painted: Int?

    /// The line sung at `now`: the last timed line that has started, or the fallback when there are
    /// no timings.
    static func lineSung(in lines: [LyricLine], at now: TimeInterval, fallback: Int?) -> Int? {
        guard lines.contains(where: { $0.isTimed }) else { return fallback }
        var index: Int?
        for (offset, line) in lines.enumerated() where line.isTimed && line.time <= now {
            index = offset
        }
        return index ?? fallback
    }

    /// The lines as the chosen style shows them. Plain drops word timings, so it always reads the
    /// line times; Apple keeps them for the word-by-word painting.
    /// Every style gets the words, so every style can sweep them word by word.
    private var shownLines: [LyricLine] { document.lines }

    private var isBrowsing: Bool {
        guard let until = browsingUntil else { return false }
        return until > Date()
    }

    var body: some View {
        WithPerceptionTracking {
            // The sung line comes from `LyricFocusWatcher`, which follows the clock. This view redraws
            // only when that line changes or the list scrolls.
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        Color.clear.frame(height: 40)
                        ForEach(Array(shownLines.enumerated()), id: \.element.id) { index, line in
                            row(line: line, index: index)
                                .id(index)
                        }
                        Color.clear.frame(height: 120)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
                    // Plain: one curve for the whole column. Apple: each line has its own delayed
                    // spring (see `appleRow`), so the column itself does not animate.
                    .animation(
                        prefs.style == .apple ? nil : (prefs.style == .mornye ? MornyeLyricMotion.scroll : Motion.standard),
                        value: liveFocus
                    )
                }
                .coordinateSpace(name: Self.scrollSpace)
                .background(LyricFocusWatcher(document: document, fallback: focusIndex, focus: $focus))
                .onPreferenceChange(LyricRowYKey.self) { positions in
                    // Readers are only on during a measurement, so this is quiet the rest of the time.
                    guard !positions.isEmpty else { return }
                    switch flipPhase {
                    case .idle:
                        break
                    case .measuringBefore:
                        flipBefore = positions
                        flipPhase = .measuringAfter
                        // After this layout pass, so the list moves on the next turn of the loop.
                        DispatchQueue.main.async {
                            guard let index = liveFocus else { return }
                            proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.5))
                        }
                    case .measuringAfter:
                        let before = flipBefore
                        flipPhase = .idle
                        measuring = false
                        applyFlip(before: before, after: positions)
                    }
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
                            // When the hold ends, the list comes back to the sung line rather than staying where it was left.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) {
                                if !isBrowsing { scrollToFocus(proxy, animated: true) }
                            }
                        }
                )
                .onAppear { scrollToFocus(proxy, animated: false) }
                .onAppear { painted = liveFocus }
                .onChange(of: liveFocus) { _ in
                    guard !isBrowsing else { return }
                    if prefs.style == .apple {
                        beginFlip(proxy)
                        // The jump first; the highlight when the jump has landed, plus the extra hold
                        // from Dev Settings (zero by default).
                        let target = liveFocus
                        let wait = jumpLanding + dev.lyricsPaintDelay / 1000
                        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                            // One animation for both lines: the old paint fades out as the new one fades in.
                            if liveFocus == target {
                                withAnimation(.easeInOut(duration: Self.paintFade)) { painted = target }
                            }
                        }
                    } else {
                        painted = liveFocus
                        scrollToFocus(proxy, animated: true)
                    }
                }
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
                            .letterSpacing(1)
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
    }


    @ViewBuilder
    private func row(line: LyricLine, index: Int) -> AnyView {
        if line.text.isEmpty { return interludeRow(line: line, index: index) }
        if prefs.style == .mornye { return mornyeRow(line: line, index: index) }

        let lead: AnyView
        switch prefs.style {
        case .plain: lead = AnyView(plainRow(line: line, index: index))
        case .apple: lead = AnyView(appleRow(line: line, index: index))
        case .bitchord: lead = AnyView(bitchordRow(line: line, index: index))
        default: lead = AnyView(tropRow(line: line, index: index))
        }
        return lead
    }

    /// An instrumental break (a timed line with no text). Dots show while it plays, in every style.
    private func interludeRow(line: LyricLine, index: Int) -> AnyView {
        if index == liveFocus && line.isTimed {
            return AnyView(
                MornyeGapDots(
                    start: line.time,
                    end: nextTime(after: index),
                    color: ink.primary,
                    reduceMotion: reduceMotion
                )
                .frame(height: 24, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            )
        }
        return AnyView(Color.clear.frame(height: 24))
    }

    /// The Mornye look, copied from Mornye's lyrics view (see `MornyeLyricMotion`). The sung line is
    /// full and the others are dimmed and blurred by distance; sung words lift as they are sung; an
    /// instrumental break shows dots while it plays.
    private func mornyeRow(line: LyricLine, index: Int) -> AnyView {
        let focus = liveFocus
        let active = index == focus
        let distance = focus.map { abs(index - $0) } ?? 0
        let size = prefs.size.points * CGFloat(dev.lyricScale)

        let content: AnyView
        if active && !line.words.isEmpty {
            content = AnyView(MornyeSungLine(
                line: line,
                size: size,
                base: ink.primary.opacity(MornyeLyricMotion.dimmed),
                fill: ink.primary
            ))
        } else {
            content = AnyView(Text(line.text)
                .foregroundColor(ink.primary.opacity(active ? 1 : MornyeLyricMotion.dimmed)))
        }

        // Backing vocals sit under their lead line, smaller and tight, and appear once it is sung.
        let sung = focus.map { index <= $0 } ?? false
        let backing: AnyView? = line.backing.isEmpty ? nil : AnyView(
            LyricBackingLines(
                lines: line.backing,
                size: size,
                color: ink.primary.opacity(active ? 0.85 : MornyeLyricMotion.dimmed)
            )
        )

        return AnyView(VStack(alignment: .leading, spacing: 0) {
            content
            .font(.system(size: size, weight: .semibold))
            .lineSpacing(LyricsSpacing.line)
            .animation(reduceMotion ? nil : MornyeLyricMotion.easeOut(), value: active)
            .animation(MornyeLyricMotion.wave(distance, reduce: reduceMotion), value: distance)
            if sung, let backing { backing.transition(.opacity) }
        }
        .blur(radius: active ? 0 : MornyeLyricMotion.blur(distance: distance, focused: focus != nil))
        .scaleEffect(active ? 1 : MornyeLyricMotion.inactiveScale, anchor: .leading)
        .padding(.vertical, LyricsSpacing.mornye)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard line.isTimed else { return }
            onSeek(line.time)
        }
        .accessibilityLabel(active ? "Current line, \(line.text)" : line.text))
    }

    /// When the next timed line starts, which ends an instrumental break.
    private func nextTime(after index: Int) -> TimeInterval {
        guard document.lines.indices.contains(index) else { return 0 }
        let line = document.lines[index]
        let next = document.lines[(index + 1)...].first(where: { $0.isTimed })
        return next?.time ?? line.time + 4
    }

    /// The Trop look, in the app's own colours: the sung line is bold and white, and the lines around
    /// it step down in size and light by their distance from it. Far lines sit back in grey.
    /// The ad-libs under a lead line, drawn inside that line's own block: a small semibold line at
    /// Mornye's ad-lib size. They take the row's opacity, blur and scale, so they move, fade and
    /// blur with the line they answer and never appear on their own.
    @ViewBuilder
    private func adLibs(_ line: LyricLine, color: Color, indent: CGFloat = 0) -> some View {
        if !line.backing.isEmpty {
            LyricBackingLines(
                lines: line.backing,
                size: prefs.size.points * CGFloat(dev.lyricScale),
                color: color
            )
            .padding(.leading, indent)
        }
    }

    private func tropRow(line: LyricLine, index: Int) -> some View {
        let active = index == liveFocus
        let distance = abs(index - (liveFocus ?? 0))

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                Text(line.text).foregroundColor(active && line.words.isEmpty ? Theme.textPrimary : Theme.textSecondary)
                if active && !line.words.isEmpty {
                    ActiveLyricText(lines: shownLines, index: index, base: Theme.textSecondary, fill: Theme.textPrimary)
                        .transition(.opacity)
                }
            }
            .font(.system(
                size: prefs.size.points * CGFloat(dev.lyricScale),
                weight: active ? .bold : .semibold
            ))
            .lineSpacing(LyricsSpacing.line)
            adLibs(line, color: Theme.textSecondary)
        }
        .opacity(Self.tropOpacity(distance))
        .scaleEffect(active ? 1 : Self.tropScale(distance), anchor: .leading)
        .padding(.vertical, LyricsSpacing.trop)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard line.isTimed else { return }
            onSeek(line.time)
        }
        .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    /// Trop style: how far a line away from the sung one is dimmed.
    static func tropOpacity(_ distance: Int) -> Double {
        switch distance {
        case 0: return 1
        case 1: return 0.7
        case 2: return 0.5
        default: return 0.32
        }
    }

    /// Trop style: how far a line away from the sung one is shrunk.
    static func tropScale(_ distance: Int) -> CGFloat {
        switch distance {
        case 0, 1: return 0.96
        case 2: return 0.92
        default: return 0.88
        }
    }

    /// The panel as it has always been: the current line lifted by light, a touch of scale.
    private func plainRow(line: LyricLine, index: Int) -> some View {
        let active = index == liveFocus
        let distance = abs(index - (liveFocus ?? 0))
        let opacity: Double = active ? 1 : (distance == 1 ? 0.55 : (distance == 2 ? 0.38 : 0.24))

        return VStack(alignment: .leading, spacing: 0) {
            Text(line.text)
                .font(.system(
                    size: prefs.size.points * CGFloat(dev.lyricScale),
                    weight: (active && dev.boldCurrent) ? .bold : .semibold
                ))
                .foregroundColor(active ? ink.primary : ink.secondary)
                .lineSpacing(LyricsSpacing.line)
            adLibs(line, color: ink.secondary)
        }
        .opacity(opacity)
        .scaleEffect(active ? 1 : 0.972, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard line.isTimed else { return }
            onSeek(line.time)
        }
        .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    /// Metrolist's size by distance from the sung line: the lines around it are nearly full size,
    /// and the ones far away shrink.
    static func metroScale(_ distance: Int) -> CGFloat {
        switch distance {
        case 0, 1: return 0.97
        case 2, 3: return 0.93
        case 4: return 0.90
        default: return 0.85
        }
    }

    /// The Apple Music look: the sung part filled, ad-libs indented, distant lines softened. One
    /// size and one weight for every line; only the light and the position change.
    private func appleRow(line: LyricLine, index: Int) -> some View {
        let active = index == (painted ?? liveFocus)
        let distance = abs(index - (liveFocus ?? 0))
        // The sung line is full. Lines further away fade and blur, as in Apple Music.
        let opacity: Double = active ? 1 : Self.appleOpacity(distance)
        let adLib = Self.isAdLib(line.text)

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                // The quiet text is always there, so the paint fades over it rather than replacing it.
                Text(line.text).foregroundColor(ink.secondary)
                if active {
                    // Only the sung line redraws on the clock; the rest are plain text.
                    if line.words.isEmpty {
                        // Line-synced: nothing to paint word by word, so the sung line is simply lit.
                        Text(line.text).foregroundColor(ink.primary).transition(.opacity)
                    } else {
                        ActiveLyricText(lines: shownLines, index: index, base: ink.secondary, fill: ink.primary)
                            .transition(.opacity)
                    }
                }
            }
            // The same face and weight as the plain style, so switching styles changes the motion
            // and not the type. It was .medium, which read as thin next to the plain lines.
            .font(.system(
                size: prefs.size.points * CGFloat(dev.lyricScale),
                weight: (active && dev.boldCurrent) ? .bold : .semibold
            ))
            .lineSpacing(LyricsSpacing.line)
            // Ad-libs sit under the line they answer, a step in from the lyric's edge, in the same block.
            adLibs(line, color: ink.secondary, indent: 16)
        }
        .opacity(adLib ? opacity * 0.8 : opacity)
        .blur(radius: active ? 0 : Self.appleBlur(distance))
        .scaleEffect(active ? 1 : Self.metroScale(distance), anchor: .leading)
        // This line's own spring, delayed by its distance from the focus: the wave.
        .animation(waveAnimation(distance), value: distance * 2 + (active ? 1 : 0))
        .padding(.leading, adLib ? 16 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard line.isTimed else { return }
            onSeek(line.time)
        }
        .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
        // Reported in the list's own space, before the displacement below, so the measurement
        // is where the line sits and not where it is being pushed to.
        .background(positionReader(index))
        .offset(y: flips[index] ?? 0)
        .animation(waveAnimation(distance), value: flips[index] ?? 0)
    }

    /// BitChord style: the focus idea of Apple, with BitChord's own numbers. The line in focus is
    /// full; the lines around it step down in opacity and blur by distance; a line not yet sung is
    /// dimmed to 45%. The rows move on one 400ms curve, and the focused row sits at full scale.
    private func bitchordRow(line: LyricLine, index: Int) -> some View {
        let active = index == (painted ?? liveFocus)
        let distance = abs(index - (liveFocus ?? 0))
        let sung = liveFocus.map { index <= $0 } ?? false
        let synced = line.isTimed
        let rowOpacity = BitChordLyricMotion.rowAlpha(synced: synced, active: active, distance: distance)
        let textOpacity = BitChordLyricMotion.litAlpha(synced: synced, sung: sung, active: active)
        return VStack(alignment: .leading, spacing: 0) {
            Text(line.text)
                .font(.system(
                    size: prefs.size.points * CGFloat(dev.lyricScale),
                    weight: .semibold
                ))
                .foregroundColor(ink.primary.opacity(textOpacity))
                .lineSpacing(LyricsSpacing.line)
            adLibs(line, color: ink.secondary)
        }
        .opacity(rowOpacity)
        .blur(radius: reduceMotion ? 0 : BitChordLyricMotion.rowBlur(synced: synced, active: active, distance: distance))
        .scaleEffect(active ? 1 : BitChordLyricMotion.inactiveScale, anchor: .leading)
        .animation(reduceMotion ? nil : BitChordLyricMotion.settle, value: active)
        .animation(reduceMotion ? nil : BitChordLyricMotion.settle, value: distance)
        // The row padding is the style's own spacing: see `LyricsSpacing`.
        .padding(.vertical, LyricsSpacing.bitchord)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            guard line.isTimed else { return }
            onSeek(line.time)
        }
        .accessibilityLabel(active ? "Current line, \(line.text)" : line.text)
    }

    /// Apple style: how far a line away from the sung one is dimmed and blurred. Nearby lines
    /// stay readable; the far ones melt into the background.
    static func appleOpacity(_ distance: Int) -> Double {
        switch distance {
        case 0, 1: return 0.55
        case 2: return 0.4
        default: return 0.3
        }
    }

    static func appleBlur(_ distance: Int) -> CGFloat {
        switch distance {
        case 0, 1: return 0.8
        case 2: return 1.4
        default: return 2.0
        }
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

    /// Apple style: the list jumps to the new line at once, and every line is shown where it was.
    /// The difference is then taken back out and springs to rest, one line after another, each
    /// after its own delay. The lines follow one path, staggered, rather than gliding as a block.
    private func beginFlip(_ proxy: ScrollViewProxy) {
        // Readers off and on again, so a second change while the first is measured still gets a
        // fresh "before" reading.
        measuring = false
        flipPhase = .measuringBefore
        DispatchQueue.main.async { measuring = true }
        // If the list did not move, no second reading arrives: give up on the measurement.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            // No "before" reading came, so the list was never moved: move it to the line now.
            if flipPhase == .measuringBefore {
                Trace.mark("lyrics flip: no reading after 0.5 s, scrolled to the line")
                scrollToFocus(proxy, animated: true)
            }
            if flipPhase != .idle {
                flipPhase = .idle
                measuring = false
            }
        }
    }

    private enum FlipPhase { case idle, measuringBefore, measuringAfter }

    /// The reader each line carries, while a focus change is being measured. Off otherwise, so a
    /// scroll does not measure every line on every frame.
    @ViewBuilder
    private func positionReader(_ index: Int) -> some View {
        if measuring {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: LyricRowYKey.self,
                    value: [index: proxy.frame(in: .named(Self.scrollSpace)).minY]
                )
            }
        } else {
            Color.clear
        }
    }

    /// How far the current line has been sung, from 0 to 1. Static, so the line that is sung can
    /// work it out itself on each clock tick, without the whole list doing so.
    static func sweepProgress(lines: [LyricLine], index: Int, now: TimeInterval) -> CGFloat {
        // A stale index (the lyrics changed under the view) must not trap the app.
        guard lines.indices.contains(index) else { return 0 }
        let line = lines[index]
        // Word timings, when the source has them (BetterLyrics, as in Metrolist): the fill follows
        // the voice word by word, so a long line is never finished before it is sung.
        if !line.words.isEmpty {
            return wordProgress(line.words, now: now)
        }
        let adLib = isAdLib(line.text)
        var end = line.time + 4
        for next in lines[(index + 1)...] where next.isTimed {
            if adLib || !isAdLib(next.text) {
                end = next.time
                break
            }
        }
        let span = min(max(end - line.time, 1), 8)
        let elapsed = now - line.time
        return CGFloat(min(max(elapsed / span, 0), 1))
    }

    /// The sung share of a word-timed line, weighted by letters so a long word takes longer to fill
    /// than a short one. A word that is still to come counts as nothing, and one that has ended as
    /// all of it.
    static func wordProgress(_ words: [LyricWord], now: TimeInterval) -> CGFloat {
        var total: CGFloat = 0
        var sung: CGFloat = 0
        for word in words {
            let weight = CGFloat(max(word.text.count, 1))
            let span = word.end - word.start
            let share: CGFloat
            if span <= 0 {
                share = now >= word.start ? 1 : 0
            } else {
                share = CGFloat(min(max((now - word.start) / span, 0), 1))
            }
            total += weight
            sung += weight * share
        }
        guard total > 0 else { return 0 }
        return min(max(sung / total, 0), 1)
    }

    private func applyFlip(before: [Int: CGFloat], after: [Int: CGFloat]) {
        var start: [Int: CGFloat] = [:]
        for (index, y) in after {
            guard let old = before[index] else { continue }
            let delta = (old - y) * CGFloat(dev.lyricsWaveJump)
            if abs(delta) > 0.5 { start[index] = delta }
        }
        guard !start.isEmpty else { return }
        // Put every line back where it was, without animating that step...
        var none = Transaction()
        none.disablesAnimations = true
        withTransaction(none) { flips = start }
        // ...then let each one spring to rest. Each line's own delay sets when it starts.
        DispatchQueue.main.async {
            flips = start.mapValues { _ in 0 }
        }
    }

    /// Metrolist's scroll length: at most 450 ms, the same for the list and for every line in it.
    static let motionDuration: Double = 0.45
    /// How long a line's paint takes to fade out or in, when the sung line changes.
    static let paintFade: Double = 0.35

    /// Metrolist's easing for every move (`LyPlusScrollEasing`), so the list and its lines travel
    /// on one curve. A spring here overshot and settled about twice as long as the scroll, which is
    /// what made the lines look as if they were wobbling after the list had stopped.
    private static let motionCurve = (0.41, 0.0, 0.12, 0.99)

    /// When the focus line's jump has landed: the duration of its move. The line is painted only
    /// once it is still, so the highlight does not appear before the line has arrived.
    private var jumpLanding: Double { Self.motionDuration }

    /// The move for one line, `distance` lines away from the focus. Its delay is the stagger: a
    /// line further away starts a little later, as Metrolist's stagger does, capped at 12 steps.
    private func waveAnimation(_ distance: Int) -> Animation {
        let (x1, y1, x2, y2) = Self.motionCurve
        let steps = min(distance, 12)
        return .timingCurve(x1, y1, x2, y2, duration: Self.motionDuration)
            .delay(Double(steps) * dev.lyricsWaveDelay / 1000)
    }

    private func scrollToFocus(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let index = liveFocus else { return }
        if animated {
            withAnimation(prefs.style == .mornye ? MornyeLyricMotion.scroll : .timingCurve(0.41, 0.0, 0.12, 0.99, duration: 0.45)) {
                proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.5))
            }
        } else {
            proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.5))
        }
    }
}

/// Follows the clock and tells the list which line is sung, only when that line changes. It is
/// the one view that redraws every tick; the list itself does not.
private struct LyricFocusWatcher: View {
    let document: LyricsDocument
    let fallback: Int?
    @Binding var focus: Int?

    @ObservedObject private var clock = PlaybackClock.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            let sung = LyricsPanelView.lineSung(in: document.lines, at: player.currentTime, fallback: fallback)
            Color.clear
                .frame(width: 0, height: 0)
                .onAppear { focus = sung }
                .onChange(of: sung) { focus = $0 }
    
        }
    }
}

/// The sung line: the only one that redraws on the clock. It works out its own progress.
struct ActiveLyricText: View {
    let lines: [LyricLine]
    let index: Int
    let base: Color
    let fill: Color

    @ObservedObject private var clock = PlaybackClock.shared
    @Environment(LocalPlayer.self) private var player: LocalPlayer
    @ObservedObject private var playerSignal = PlayerSignal.shared

    var body: some View {
        WithPerceptionTracking {
            LyricSweep(
                text: lines[index].text,
                progress: LyricsPanelView.sweepProgress(lines: lines, index: index, now: player.currentTime),
                base: base,
                fill: fill
            )
    
        }
    }
}

/// Reports every line's position in the lyric list's scroll space.
struct LyricRowYKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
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
        WithPerceptionTracking {
            Text(text)
                .foregroundColor(base)
                .overlay(
                    Text(text)
                        .foregroundColor(fill)
                        .mask(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                )
    
        }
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

/// Backing vocals (ad-libs) under their lead line: smaller than the lyric, and tight, as in Mornye.
struct LyricBackingLines: View {
    let lines: [String]
    let size: CGFloat
    let color: Color

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .font(.system(size: size * CGFloat(MornyeLyricMotion.backingScale), weight: .semibold))
                        .foregroundColor(color)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    
        }
    }
}

/// BitChord's lyric numbers (`LyricsPanelModel.swift` in BitChord-iOS, GPL-3.0). Opacity and blur
/// fall off by distance from the focused line.
enum BitChordLyricMotion {
    /// Row opacity by distance from the focused line: 0, 1, 2, 3, and 4 or more lines away.
    static let falloffAlpha: [Double] = [1, 0.8, 0.7, 0.58, 0.46]
    static let falloffBlur: [CGFloat] = [0, 1, 1, 1.7, 2.4]
    static let inactiveScale: CGFloat = 0.98
    /// Text opacity for a line not yet sung.
    static let unsungAlpha = 0.45

    /// BitChord's panel runs on a 400ms cubic curve, which needs iOS 17. This is the nearest iOS 15 ease.
    static let settle = Animation.easeInOut(duration: 0.4)

    private static func step(_ distance: Int) -> Int { min(abs(distance), falloffAlpha.count - 1) }

    static func rowAlpha(synced: Bool, active: Bool, distance: Int) -> Double {
        if !synced { return 0.95 }
        if active { return 1 }
        return falloffAlpha[step(distance)]
    }

    static func rowBlur(synced: Bool, active: Bool, distance: Int) -> CGFloat {
        if !synced || active { return 0 }
        return falloffBlur[step(distance)]
    }

    static func litAlpha(synced: Bool, sung: Bool, active: Bool) -> Double {
        (!synced || sung || active) ? 1 : unsungAlpha
    }
}

/// Spacing between lyric lines. Every style starts from plain's spacing: 2 pt between the lines of
/// a wrapped lyric and no padding between rows. Each style then adds its own row padding, so the
/// styles still look different, with plain the tightest and BitChord the most open.
enum LyricsSpacing {
    static let line: CGFloat = 2
    /// Row padding above and below each line (so two rows are twice this apart).
    static let plain: CGFloat = 0
    static let apple: CGFloat = 0
    static let trop: CGFloat = 0
    static let mornye: CGFloat = 0
    static let bitchord: CGFloat = 0
}
