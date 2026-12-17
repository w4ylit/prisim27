import SwiftUI
import UIKit
import QuartzCore

//  LyricsPanel.swift
//
//  Ported from BitChord-iOS (github.com/maanya145/BitChord-iOS), which is
//  licensed under GPL-3.0 — used here for personal, undistributed use with
//  the user's approval. Design and motion are the donor's; the code has
//  been reworked for this app:
//  - Line-timed lyrics only: word sweep, particles, duets, translations,
//    picks/share, and gap rows are stripped (line-synced sources draw a
//    single brightness in the donor anyway).
//  - UIKit text drawing replaced with SwiftUI Text.
//  - iOS 17/18 APIs shimmed to the iOS 15 floor (@Observable →
//    ObservableObject, .smooth → spring, onChange(initial:)/two-param →
//    onAppear+one-param, onGeometryChange → preferences,
//    withAnimation(completionCriteria:) → asyncAfter).
//  - Type and metrics scaled from the donor's 375pt baseline to the
//    4-inch 320pt screen (34pt → 29pt heavy, gutter 30 → 26).

// MARK: - Frame clock (donor: LyricFrameClock)

/// The song position ticking at display rate. The player reports a few
/// times a second — fine for a scrubber, too coarse for a highlight that
/// keeps up with a singer — so this carries the last report forward on a
/// display link between reports and treats a discontinuity as a seek.
/// Deliberately not observable: sixty updates a second must not invalidate
/// SwiftUI bodies; the panel's line-level state is published through
/// `onTick` only when it actually changes.
final class LyricFrameClock {
    private(set) var positionMs: Int = 0
    private(set) var isPlaying = false

    /// Called on every advance with the new position, before the panel redraws.
    var onTick: ((Int) -> Void)?

    /// Reads the engine's position and play state directly, used to
    /// re-sync the moment frames resume.
    var source: (() -> (positionMs: Int, isPlaying: Bool))?

    var isRunnable = true {
        didSet {
            if isRunnable, !oldValue { resync() }
            if !isRunnable { lastFrameAt = nil }
            updateLink()
        }
    }

    private var reportedMs = 0
    private var reportedAt: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var lastFrameAt: CFTimeInterval?
    private static let frameGap: CFTimeInterval = 0.25
    /// A report this far from the held position is a seek, not a drift correction.
    private static let seekThresholdMs = 750

    private var now: () -> CFTimeInterval = { CACurrentMediaTime() }

    init(positionMs: Int = 0, isPlaying: Bool = false) {
        self.positionMs = positionMs
        self.isPlaying = isPlaying
        reportedMs = positionMs
        reportedAt = now()
    }

    /// A new track: forget the last one's reports so they can't read as a seek.
    func reset(positionMs: Int, isPlaying: Bool) {
        self.positionMs = positionMs
        self.isPlaying = isPlaying
        reportedMs = positionMs
        reportedAt = now()
        publish()
        updateLink()
    }

    /// A position report from the player (4 Hz from the engine's timer).
    func report(positionMs reported: Int, isPlaying: Bool) {
        let at = now()
        let predicted = reportedMs + (isPlaying ? Int(((at - reportedAt) * 1_000).rounded()) : 0)
        if !isPlaying || abs(reported - predicted) > Self.seekThresholdMs {
            // Seek (or a pause nobody watched): jump to the report.
            positionMs = reported
        }
        // Otherwise hold the display position; advancing continues from here.
        reportedMs = reported
        reportedAt = at
        self.isPlaying = isPlaying
        publish()
        updateLink()
    }

    /// Reconciles with the engine right now: on resume and when frames restart.
    func resync() {
        guard let source = source else { return }
        let current = source()
        if current.isPlaying, isPlaying, current.positionMs == reportedMs { return }
        report(positionMs: current.positionMs, isPlaying: current.isPlaying)
    }

    /// One frame: advance from the authoritative report, never the held value,
    /// so small corrections can't accumulate into drift.
    func advance() {
        let at = now()
        let resumed = lastFrameAt.map { at - $0 > Self.frameGap } ?? true
        lastFrameAt = at
        if resumed { resync() }
        if isPlaying {
            let elapsed = max(Int(((at - reportedAt) * 1_000).rounded()), 0)
            positionMs = reportedMs + elapsed
        }
        publish()
    }

    /// The view reappeared: catch up and restart the frame loop.
    func resume() {
        resync()
        updateLink()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameAt = nil
    }

    private func publish() {
        onTick?(positionMs)
    }

    private func updateLink() {
        let wanted = isRunnable && isPlaying
        if wanted, displayLink == nil {
            let link = CADisplayLink(target: LyricDisplayLinkTarget(self), selector: #selector(LyricDisplayLinkTarget.step))
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else if !wanted, let link = displayLink {
            link.invalidate()
            displayLink = nil
        }
    }
}

/// Holds the clock weakly so the display link (which retains its target)
/// can't keep it alive.
private final class LyricDisplayLinkTarget {
    weak var clock: LyricFrameClock?
    init(_ clock: LyricFrameClock) { self.clock = clock }

    @objc func step(_ link: CADisplayLink) {
        guard let clock = clock else { return link.invalidate() }
        clock.advance()
    }
}

// MARK: - Metrics (donor: LyricsPanelMetrics, SE-scaled)

enum LyricsPanelMetrics {
    /// Where the sung line's top rests while the page follows it.
    static let followTop: CGFloat = 26
    /// The fade at the list's top and bottom edges.
    static let edgeFade: CGFloat = 24
    static let followAnchor = UnitPoint(x: 0.5, y: 0)
}

// MARK: - Row style (donor: LyricRowStyle — unchanged constants)

enum LyricRowStyle {
    /// Indexed by distance from the playing line; last entry stands for everything further.
    static let falloffAlpha: [Double] = [1, 0.8, 0.7, 0.58, 0.46]
    static let falloffBlur: [CGFloat] = [0, 1, 1, 1.7, 2.4]
    static let browsingAlpha = 0.8
    static let inactiveScale: CGFloat = 0.98
    static let pressedScale: CGFloat = 0.96
    /// A not-yet-sung line on a line-synced source (donor's unsung tail).
    static let unsungAlpha = 0.45
    static let plainAlpha = 0.95
    /// Apple's bloom on the line being sung, at its strongest.
    static let glowAlpha: CGFloat = 0.62

    static func step(forDistance distance: Int) -> Int { min(abs(distance), falloffAlpha.count - 1) }

    static func alpha(synced: Bool, active: Bool, browsing: Bool, distance: Int) -> Double {
        if !synced { return plainAlpha }
        if active { return 1 }
        if browsing { return browsingAlpha }
        return falloffAlpha[step(forDistance: distance)]
    }

    static func blur(synced: Bool, active: Bool, browsing: Bool, distance: Int) -> CGFloat {
        if !synced || browsing || active { return 0 }
        return falloffBlur[step(forDistance: distance)]
    }

    static func scale(pressed: Bool, active: Bool) -> CGFloat {
        if pressed { return pressedScale }
        return active ? 1 : inactiveScale
    }

    /// Whole-line brightness: lit once it starts, held back before its stamp.
    static func litAlpha(synced: Bool, sung: Bool, active: Bool) -> Double {
        (!synced || sung || active) ? 1 : unsungAlpha
    }
}

// MARK: - Motion (donor: LyricMotion / LyricFollow / LyricHandover)

enum LyricMotion {
    /// Away quickly, in slowly and softly — one curve for dimming, blurring,
    /// scaling and the scroll (donor: Android's LYRIC_EASING).
    static func easing(milliseconds: Int) -> Animation {
        .timingCurve(0.41, 0, 0.12, 0.99, duration: Double(milliseconds) / 1_000)
    }

    static let settle = easing(milliseconds: 400)

    /// What Reduce Motion puts in place of the travel: a short, gentle ease.
    static let reduced = Animation.easeInOut(duration: 0.2)

    static func easing(milliseconds: Int, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : easing(milliseconds: milliseconds)
    }
}

/// How the page gets to the playing line.
enum LyricFollow: Equatable {
    /// The first placement of a track: straight to the line, no travel.
    case jump
    /// The line is on screen: the run-up's own duration, on the panel's curve.
    case glide(milliseconds: Int)
    /// The line is somewhere off screen (a seek): the list's own staged scroll.
    case staged
    /// Reduce Motion: a short, gentle ease.
    case shortEase

    var animation: Animation? {
        switch self {
        case .jump: return nil
        case .glide(let milliseconds): return LyricMotion.easing(milliseconds: milliseconds)
        // Donor uses .smooth (iOS 17); a critically damped spring matches it.
        case .staged: return .spring(response: 0.5, dampingFraction: 1)
        case .shortEase: return LyricMotion.reduced
        }
    }

    var durationMs: Int {
        switch self {
        case .jump: return 0
        case .glide(let milliseconds): return milliseconds
        case .staged: return 500
        case .shortEase: return 200
        }
    }

    static func follow(placed: Bool, systemReduceMotion: Bool, rowOnScreen: Bool, leadMs: Int) -> LyricFollow {
        if !placed { return .jump }
        if systemReduceMotion { return .shortEase }
        return rowOnScreen ? .glide(milliseconds: leadMs) : .staged
    }
}

/// How the rows fan out as the page moves between lines (donor:
/// LyricHandover — three steps, 6% fraction, the same curve as the scroll).
enum LyricHandover {
    static let steps = 3
    static let fraction = 0.06

    static func spanMs(durationMs: Int) -> Double { Double(durationMs) * (1 + fraction * Double(steps)) }

    static func delayMs(behind: Int, durationMs: Int) -> Double {
        Double(min(max(behind, 0), steps)) * fraction * Double(durationMs)
    }

    static func behind(index: Int, focus: Int, delta: CGFloat) -> Int {
        delta >= 0 ? index - focus : focus - index
    }

    /// The donor's curve y(x) for the cubic (0.41, 0) → (0.12, 0.99);
    /// solved by bisection (UnitCurve.bezier is iOS 16+).
    static func eased(_ t: Double) -> Double {
        let x1 = 0.41, y1 = 0.0, x2 = 0.12, y2 = 0.99
        func curve(_ s: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - s
            return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<16 {
            let mid = (lo + hi) / 2
            if curve(mid, x1, x2) < t { lo = mid } else { hi = mid }
        }
        let s = (lo + hi) / 2
        return curve(s, y1, y2)
    }

    static func shift(delta: CGFloat, elapsedMs: Double, durationMs: Int, delayMs: Double) -> CGFloat {
        guard delayMs > 0, durationMs > 0 else { return 0 }
        func at(_ ms: Double) -> Double { eased(min(max(ms / Double(durationMs), 0), 1)) }
        return delta * CGFloat(at(elapsedMs) - at(elapsedMs - delayMs))
    }
}

// MARK: - Panel line + model (donor: LyricsPanelModel)

/// One row of the panel, derived from the engine's lyric lines.
struct PanelLine: Identifiable, Equatable {
    let id: Int
    let text: String
    let timeMs: Int
    let isTimed: Bool
}

/// The panel's line-level state: which rows are being sung, which one the
/// page is heading for, and whether the reader has taken over the scroll.
/// Updated from the frame clock, published only when a value changes.
final class LyricsPanelModel: ObservableObject {
    @Published private(set) var lines: [PanelLine] = []
    @Published private(set) var isSynced = false
    @Published private(set) var activeRows: [Int] = []
    @Published private(set) var scrollLine = -1
    @Published private(set) var leadLine = -1
    @Published var browsing = false
    @Published var isScrolling = false

    /// The row the stack arranges itself around.
    var focusLine: Int { leadLine >= 0 ? leadLine : scrollLine }

    func setLines(_ lines: [PanelLine]) {
        guard lines != self.lines else { return }
        self.lines = lines
        isSynced = lines.contains { $0.isTimed && $0.timeMs > 0 }
        activeRows = []
        scrollLine = -1
        leadLine = -1
    }

    /// Re-derives the line-level state for a lyric position. Cheap, and
    /// silent unless something changed.
    func update(positionMs: Int) {
        guard isSynced else {
            if !activeRows.isEmpty { activeRows = [] }
            if scrollLine != -1 { scrollLine = -1 }
            if leadLine != -1 { leadLine = -1 }
            return
        }
        let active = Self.activeIndex(lines: lines, positionMs: positionMs)
        let rows = active.map { [$0] } ?? []
        if rows != activeRows { activeRows = rows }
        let scroll = active ?? -1
        if scroll != scrollLine { scrollLine = scroll }
        let ahead = positionMs + Self.scrollLeadMs(lines: lines, positionMs: positionMs)
        let lead = Self.activeIndex(lines: lines, positionMs: ahead) ?? -1
        if lead != leadLine { leadLine = lead }
    }

    func isActive(_ index: Int) -> Bool { isSynced && activeRows.contains(index) }

    /// Signed distance from the line being sung.
    func offset(of index: Int) -> Int { scrollLine < 0 ? 0 : index - scrollLine }

    /// The row whose span contains `positionMs` (donor: LyricFocus.activeRows,
    /// single-voice reduction).
    static func activeIndex(lines: [PanelLine], positionMs: Int) -> Int? {
        var result: Int? = nil
        for (index, line) in lines.enumerated() where line.isTimed {
            if line.timeMs <= positionMs { result = index } else { break }
        }
        return result
    }

    /// The run-up: how far ahead the page heads for the next words. The
    /// donor reads this from its Lyrics module; here it is the time until
    /// the next line starts, capped at 1.2s — so a glide lasts exactly as
    /// long as the tail left on the current line and lands as the next
    /// one begins (donor: LyricFocus.scrollLeadMs).
    static func scrollLeadMs(lines: [PanelLine], positionMs: Int) -> Int {
        guard let active = activeIndex(lines: lines, positionMs: positionMs),
              active + 1 < lines.count,
              lines[active + 1].isTimed else { return 400 }
        let untilNext = lines[active + 1].timeMs - positionMs
        return min(max(untilNext, 200), 1_200)
    }
}

// MARK: - Panel

/// The lyrics panel proper: the donor's list, follow, fan and browse
/// behaviour, line-only and bound to this app's engine.
struct BitChordLyricsPanel: View {
    @ObservedObject var engine: MusicEngine

    @StateObject private var model = LyricsPanelModel()
    @State private var clock = LyricFrameClock()
    @State private var fan = LyricFan()
    @State private var rowTops = RowTops()
    @State private var followScroll = FollowScroll()
    @State private var placedTrack: UInt64?
    @State private var visibleRows = Set<Int>()
    @State private var viewportHeight: CGFloat = 0
    @State private var followRetry: Date?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private static let space = "lyrics.panel"

    private var trackKey: UInt64? { engine.currentTrack?.id }

    private var panelLines: [PanelLine] {
        engine.syncedLyrics.enumerated().map { index, line in
            PanelLine(id: index, text: line.text, timeMs: Int(line.time * 1_000), isTimed: line.isTimed)
        }
    }

    var body: some View {
        ZStack {
            if engine.isLoadingLyrics {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Loading lyrics…")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(.top, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if model.lines.isEmpty {
                Text("No lyrics available for this track")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.55))
                    .padding(.top, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                list
            }

            // The donor's LyricClockFeed: engine reports → clock.
            Color.clear
                .frame(width: 1, height: 1)
                .onAppear { applyLines(); connect(reset: true); clock.isRunnable = true }
                .onDisappear { clock.isRunnable = false; clock.stop() }
                .onChange(of: engine.syncedLyrics) { _ in applyLines() }
                .onChange(of: trackKey) { _ in connect(reset: true) }
                .onReceive(engine.$currentTime) { position in
                    clock.report(positionMs: Int(position * 1_000), isPlaying: engine.isPlaying)
                }
                .onReceive(engine.$isPlaying) { playing in
                    clock.report(positionMs: Int(engine.currentTime * 1_000), isPlaying: playing)
                }
                .accessibilityHidden(true)
        }
        .onAppear {
            // Strong capture: the clock is released with the view and the
            // model holds no reference back, so there is no cycle.
            clock.onTick = { position in
                model.update(positionMs: position)
            }
        }
    }

    private func applyLines() {
        model.setLines(panelLines)
        model.update(positionMs: clock.positionMs)
    }

    private func connect(reset: Bool) {
        let engine = self.engine
        clock.source = {
            (positionMs: Int(engine.currentTime * 1_000), isPlaying: engine.isPlaying)
        }
        if reset {
            clock.reset(
                positionMs: Int(engine.currentTime * 1_000),
                isPlaying: engine.isPlaying
            )
        }
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.lines) { line in
                        row(index: line.id, line: line)
                            .modifier(LyricFanOut(
                                elapsedMs: fan.elapsedMs,
                                delta: fan.delta,
                                durationMs: fan.durationMs,
                                delayMs: LyricHandover.delayMs(
                                    behind: LyricHandover.behind(index: line.id, focus: model.focusLine, delta: fan.delta),
                                    durationMs: fan.durationMs
                                )
                            ))
                            .id(line.id)
                            .background(
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: RowTopsKey.self,
                                        value: [line.id: geometry.frame(in: .named(Self.space)).minY]
                                    )
                                }
                            )
                            .onAppear { visibleRows.insert(line.id) }
                            .onDisappear {
                                visibleRows.remove(line.id)
                                rowTops.tops[line.id] = nil
                            }
                    }
                }
                // The donor's gutter (30 @ 375pt) scaled to 4-inch: the
                // player column already carries 20pt, rows add 6.
                .padding(.horizontal, 6)
                // Room to scroll the last line up to the top of the page.
                .padding(.bottom, viewportHeight * 0.8)
                // The donor's contentMargins(.top) stand-in: a UIKit inset
                // the followed line rests above (and scrollTo positions
                // against) — without it the edge fade would eat the line.
                .background(ScrollViewTopInset(inset: LyricsPanelMetrics.followTop))
            }
            .coordinateSpace(name: Self.space)
            .mask(fadingEdges)
            .onPreferenceChange(RowTopsKey.self) { rowTops.tops = $0 }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ViewportHeightKey.self,
                        value: geo.size.height
                    )
                }
            )
            .onPreferenceChange(ViewportHeightKey.self) { viewportHeight = $0 }
            .modifier(ScrollBrowsingTracking(model: model))
            .onAppear { follow(proxy) }
            .onChange(of: followKey) { _ in follow(proxy) }
            .task(id: followRetry) {
                guard let wake = followRetry else { return }
                let nanos = UInt64(max(wake.timeIntervalSinceNow, 0) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                followRetry = nil
                follow(proxy)
            }
            .task(id: BrowseTimer(browsing: model.browsing, activeOnScreen: activeOnScreen, scrolling: model.isScrolling, playing: engine.isPlaying)) {
                // Paused, there's no song to follow back to: a hand scroll stays.
                guard engine.isPlaying, model.browsing, activeOnScreen, !model.isScrolling else { return }
                try? await Task.sleep(nanoseconds: 600_000_000)
                if !Task.isCancelled { model.browsing = false }
            }
            .task(id: BrowseTimer(browsing: model.browsing, activeOnScreen: false, scrolling: model.isScrolling, playing: engine.isPlaying)) {
                guard engine.isPlaying, model.browsing, !model.isScrolling else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled { model.browsing = false }
            }
        }
    }

    private struct FollowKey: Equatable {
        var focus: Int
        var browsing: Bool
        var track: UInt64?
        var height: CGFloat
    }

    private var followKey: FollowKey {
        FollowKey(
            focus: model.focusLine,
            browsing: model.browsing,
            track: trackKey,
            height: viewportHeight > 0 ? 1 : 0
        )
    }

    private var activeOnScreen: Bool { visibleRows.contains(model.focusLine) }

    private struct BrowseTimer: Hashable {
        var browsing: Bool
        var activeOnScreen: Bool
        var scrolling: Bool
        var playing: Bool
    }

    /// Keeps the line being sung at the top of the page, arriving on the
    /// run-up's own duration and curve so the move ends as the words start.
    private func follow(_ proxy: ScrollViewProxy) {
        let focus = model.focusLine
        guard model.isSynced, !model.browsing,
              model.lines.indices.contains(focus), viewportHeight > 0 else { return }

        // An animated scrollTo issued while the last one is still running is
        // lost: a line that lands mid-move waits for that move to finish.
        let now = Date()
        if let left = followScroll.remaining(track: trackKey ?? 0, now: now) {
            if followRetry == nil {
                followRetry = now.addingTimeInterval(left + 0.02)
            }
            return
        }
        if followRetry != nil { followRetry = nil }

        let runUp = LyricsPanelModel.scrollLeadMs(lines: model.lines, positionMs: clock.positionMs)
        let motion = LyricFollow.follow(
            placed: placedTrack == trackKey,
            systemReduceMotion: systemReduceMotion,
            rowOnScreen: visibleRows.contains(focus),
            leadMs: runUp
        )
        placedTrack = trackKey
        followScroll.began(track: trackKey ?? 0, now: now, duration: Double(motion.durationMs) / 1_000)

        // Only a glide fans the rows.
        if case .glide = motion {} else if fan.elapsedMs != 0 { endFan(run: fan.run) }

        guard let animation = motion.animation else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(focus, anchor: LyricsPanelMetrics.followAnchor)
            }
            return
        }
        if case .glide(let milliseconds) = motion { startFan(to: focus, durationMs: milliseconds) }
        withAnimation(animation) {
            proxy.scrollTo(focus, anchor: LyricsPanelMetrics.followAnchor)
        }
    }

    /// Sets the rows after `focus` off behind the page (donor: startFan —
    /// completionCriteria shimmed with asyncAfter).
    private func startFan(to focus: Int, durationMs: Int) {
        let idle = fan.elapsedMs == 0
        guard idle, let top = rowTops.tops[focus], abs(top - LyricsPanelMetrics.followTop) > 1 else {
            if !idle { endFan(run: fan.run) }
            return
        }
        let run = fan.run + 1
        let span = LyricHandover.spanMs(durationMs: durationMs)
        fan = LyricFan(run: run, delta: top - LyricsPanelMetrics.followTop, durationMs: durationMs, elapsedMs: 0)
        withAnimation(.linear(duration: span / 1_000)) {
            fan.elapsedMs = span
        }
        // BitChordLyricsPanel is a struct: capture the value directly
        // (the @State storage it writes to is shared, not copied).
        DispatchQueue.main.asyncAfter(deadline: .now() + span / 1_000 + 0.05) {
            self.endFan(run: run)
        }
    }

    /// Every row is back in its place by now, so dropping the offsets moves nothing.
    private func endFan(run: Int) {
        guard fan.run == run else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { fan = LyricFan(run: run) }
    }

    private var fadingEdges: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: LyricsPanelMetrics.edgeFade)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: LyricsPanelMetrics.edgeFade)
        }
    }

    // MARK: Rows

    private func row(index: Int, line: PanelLine) -> some View {
        let synced = model.isSynced
        let offset = model.offset(of: index)
        let active = model.isActive(index)
        let alpha = LyricRowStyle.alpha(synced: synced, active: active, browsing: model.browsing, distance: offset)
        let blur = LyricRowStyle.blur(synced: synced, active: active, browsing: model.browsing, distance: offset)
        let lit = LyricRowStyle.litAlpha(synced: synced, sung: offset < 0, active: active)
        let glow: CGFloat = (active && !model.browsing && !systemReduceMotion) ? LyricRowStyle.glowAlpha : 0

        return PanelLyricRow(
            line: line,
            active: active,
            alpha: alpha,
            blur: blur,
            lit: lit,
            glow: glow,
            systemReduceMotion: systemReduceMotion,
            onSeek: {
                guard line.isTimed else { return }
                engine.seek(to: Double(line.timeMs) / 1_000)
            }
        )
    }
}

/// One line of the song: heavy type, falloff dim/blur, the active line's
/// bloom, pressed scale about the leading edge, tap to seek.
private struct PanelLyricRow: View {
    let line: PanelLine
    let active: Bool
    let alpha: Double
    let blur: CGFloat
    let lit: Double
    let glow: CGFloat
    let systemReduceMotion: Bool
    let onSeek: () -> Void

    var body: some View {
        Button(action: onSeek) {
            Text(line.text)
                // Donor's synced typeface (34/41 heavy @375pt) scaled to
                // the 4-inch screen, with a 3pt vertical pad approximating
                // its 41pt line box.
                .font(.system(size: 29, weight: .heavy))
                .foregroundColor(.white.opacity(lit))
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
                .shadow(color: .white.opacity(glow), radius: glow > 0 ? 10 : 0)
        }
        .buttonStyle(PanelRowButtonStyle(active: active, systemReduceMotion: systemReduceMotion))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .disabled(!line.isTimed)
        .opacity(alpha)
        .blur(radius: blur)
        .animation(LyricMotion.easing(milliseconds: 400, reduceMotion: systemReduceMotion), value: alpha)
        .animation(LyricMotion.easing(milliseconds: 400, reduceMotion: systemReduceMotion), value: blur)
        .accessibilityLabel(line.text)
        .accessibilityAddTraits(line.isTimed ? .isButton : .isStaticText)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Dips under a finger the way a button does, and scales about the edge
/// the line is written from (donor: LyricRowButtonStyle).
private struct PanelRowButtonStyle: ButtonStyle {
    let active: Bool
    let systemReduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(LyricRowStyle.scale(pressed: configuration.isPressed, active: active), anchor: .leading)
            .animation(LyricMotion.easing(milliseconds: configuration.isPressed ? 120 : 400, reduceMotion: systemReduceMotion), value: configuration.isPressed)
            .animation(LyricMotion.easing(milliseconds: 400, reduceMotion: systemReduceMotion), value: active)
    }
}

// MARK: - Scroll tracking (donor: ScrollInteractionTracking iOS<18 branch)

/// A simultaneous drag sees the same finger: reading takes over following,
/// and the list reports whether it is moving.
private struct ScrollBrowsingTracking: ViewModifier {
    @ObservedObject var model: LyricsPanelModel

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { _ in
                    if !model.browsing { model.browsing = true }
                    if !model.isScrolling { model.isScrolling = true }
                }
                .onEnded { _ in model.isScrolling = false }
        )
    }
}

// MARK: - Fan machinery (donor: LyricFan / FollowScroll / RowTops / LyricFanOut)

/// One move of the page to a new line, as the rows behind it see it.
private struct LyricFan: Equatable {
    var run = 0
    var delta: CGFloat = 0
    var durationMs = 0
    /// Milliseconds into the move: animated inside a linear animation so
    /// rows read it frame by frame without rebuilding the list.
    var elapsedMs: Double = 0
}

/// When the page's last move ends, and which track it was moving over.
private final class FollowScroll {
    private var busyUntil: Date?
    private var busyTrack: UInt64?

    func remaining(track: UInt64, now: Date) -> TimeInterval? {
        guard busyTrack == track, let busy = busyUntil, now < busy else { return nil }
        return busy.timeIntervalSince(now)
    }

    func began(track: UInt64, now: Date, duration: TimeInterval) {
        busyTrack = track
        busyUntil = now.addingTimeInterval(duration)
    }
}

/// Row tops live in a reference so preference updates during a scroll
/// don't rebuild the list (donor's RowTops, same reason).
private final class RowTops {
    var tops: [Int: CGFloat] = [:]
}

private struct RowTopsKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The lyrics page's height — drives the run-up window and the bottom pad.
private struct ViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Holds a row back against the page's own scroll so the rows after the
/// focus trail the move (donor: LyricFanOut).
private struct LyricFanOut: GeometryEffect {
    var elapsedMs: Double
    let delta: CGFloat
    let durationMs: Int
    let delayMs: Double

    var animatableData: Double {
        get { elapsedMs }
        set { elapsedMs = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: 0,
            y: LyricHandover.shift(delta: delta, elapsedMs: elapsedMs, durationMs: durationMs, delayMs: delayMs)
        ))
    }
}

/// iOS 15 stand-in for the donor's `contentMargins(.top, for: .scrollContent)`.
/// Attaches inside the scroll content and walks the responder chain to the
/// hosting `UIScrollView`, so the followed line rests `followTop` below the
/// page's top edge instead of underneath the fade mask.
private struct ScrollViewTopInset: UIViewRepresentable {
    let inset: CGFloat

    func makeUIView(context: Context) -> UIView {
        let probe = UIView(frame: .zero)
        probe.isUserInteractionEnabled = false
        DispatchQueue.main.async {
            var responder: UIResponder? = probe
            while let current = responder {
                if let scrollView = current as? UIScrollView {
                    scrollView.contentInset.top = inset
                    scrollView.verticalScrollIndicatorInsets.top = inset
                    return
                }
                responder = current.next
            }
        }
        return probe
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
