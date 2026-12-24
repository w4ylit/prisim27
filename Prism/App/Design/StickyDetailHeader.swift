import SwiftUI

/// The sticky bar, as one modifier, for every scrolling page in the app.
///
/// Two kinds of page wear it, and they differ in one thing:
///
/// - **A detail page** (artist, album, playlist) has a way back. Its bar is 48 points with a
///   chevron, the name in bold and the subtitle under it. At the top of the page the chevron is
///   white in a translucent black circle over the photograph; as the bar's material arrives the
///   circle fades and the chevron turns to the bar's own ink.
/// - **A tab** (home, library, settings) has nothing to go back to. Its bar is 40 points with the
///   tab's name and nothing else, and it takes no touches at all.
///
/// Both read the same thing: a zero-height tracker placed in the page's own scroll content
/// publishes how far the content has moved, and the modifier turns that into one number, `shown`,
/// that drives everything in the bar. The bar follows the scroll one-to-one. There is no animation
/// on `shown`, because an animation on a value that the scroll already drives is what made the
/// old bar lag behind the finger.
///
/// The backdrop extends up behind the status bar, so the glass reaches the top of the screen when
/// it appears rather than stopping at a line under the clock.

/// The scroll offset of a page, read by `StickyHeaderModifier`. One key for detail pages and tabs
/// alike, because a tab is a page that happens to have no back button.
struct StickyScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Reports how far a page's content has travelled inside the named coordinate space.
///
/// Place it in one of two ways, with the same space name as the scroll view the header is attached
/// to:
///
/// - as a **background** of the page's first content stack, which is the form to use when that
///   stack has a spacing: a zero-height view as the first child would still take a gap;
/// - as the **first child** of a stack with no spacing, which is what the detail pages do.
///
/// It is zero-height and draws nothing, and it does not take touches.
struct StickyScrollTracker: View {
    let space: String

    var body: some View {
        ScrollOffsetProbe(space: space)
            .frame(height: 0)
            .allowsHitTesting(false)
    }
}

/// The name of the notification a page's scroll offset is posted under.
enum StickyScrollOffset {
    static func name(for space: String) -> Notification.Name {
        Notification.Name("prism.scrollOffset." + space)
    }
}

/// Reads how far a page has scrolled from the UIKit scroll view it sits in.
///
/// The SwiftUI preference route did not reach the bar on the pages that use it: the bar stayed
/// hidden at every depth. This asks the scroll view itself, by walking up from a zero-size view
/// placed in the page's content to the `UIScrollView` that owns it, and watching its content
/// offset. The offset is posted for the bar of the same space to read.
struct ScrollOffsetProbe: UIViewRepresentable {
    let space: String

    func makeUIView(context: Context) -> ProbeView {
        ProbeView(space: space)
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.space = space
        view.attach()
    }

    final class ProbeView: UIView {
        var space: String
        private weak var scroll: UIScrollView?
        private var observation: NSKeyValueObservation?

        init(space: String) {
            self.space = space
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) {
            fatalError("ScrollOffsetProbe is built in code only")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        /// Finds the scroll view once, and again if the probe has moved to a different one.
        func attach() {
            var view: UIView? = superview
            while let current = view, !(current is UIScrollView) {
                view = current.superview
            }
            guard let found = view as? UIScrollView, found !== scroll else { return }
            scroll = found
            let name = StickyScrollOffset.name(for: space)
            observation = found.observe(\.contentOffset, options: [.initial, .new]) { scrollView, _ in
                // How far the content has moved from its resting place. The raw offset starts at minus
                // the top inset (the status bar), so at rest it is not zero: a tab bar read that as
                // having scrolled and showed itself at the top of the page. Adding the inset back
                // makes rest read zero, and the content goes negative as the page is pushed up.
                let moved = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
                NotificationCenter.default.post(
                    name: name,
                    object: nil,
                    userInfo: ["offset": Double(moved)]
                )
            }
        }
    }
}

/// The backdrop behind a sticky bar: the system's thin material, a wash of the bar's colour over
/// it, and the same thing solid when the user has turned glass off.
///
/// Its opacity is the bar's `shown`, so it is invisible at the top of the page and fully there once
/// the name has gone.
struct StickyBarBackdrop: View {
    var tint: Color = Theme.background
    var strength: Double = 0.55
    var opacity: Double

    var body: some View {
        ZStack {
            if Glass.enabled {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(opacity)
                Rectangle()
                    .fill(tint.opacity(strength * opacity))
            } else {
                tint.opacity(0.96 * opacity)
            }
        }
    }
}

struct StickyHeaderModifier: ViewModifier {
    let title: String
    var subtitle: String?
    /// The page's scroll coordinate space. One per page, so a page pushed from a page cannot read
    /// its parent's offset.
    let space: String
    /// The scroll distance at which the bar starts to show and is fully there. In points, from the
    /// content's own top: the same two numbers a hero fades its facts on, so the name and the bar
    /// meet instead of one leaving before the other arrives.
    var fadeStart: CGFloat
    var fadeEnd: CGFloat
    /// Detail pages have a way back; tabs do not.
    var showsBack: Bool

    @Environment(\.presentationMode) private var presentation
    @State private var shown: CGFloat = 0

    private var barHeight: CGFloat { showsBack ? 48 : 40 }

    /// The name is the same size and weight as the way back on a detail page — one line of bold
    /// text — and the tab's own title style on a tab.
    private var titleFont: Font {
        showsBack ? Font.system(size: 16, weight: .bold) : Theme.title(15)
    }

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: space)
            .onReceive(NotificationCenter.default.publisher(for: StickyScrollOffset.name(for: space))) { note in
                guard let offset = note.userInfo?["offset"] as? Double else { return }
                // Detail pages can be turned off with `StickyTitles`; tab bars always show.
                // Tabs follow the same switch as detail pages now. Their name was drawn as a stiff line
                // above the screen's own large title, so it stays off until the design is settled.
                let enabled = StickyTitles.enabled
                let next = enabled
                    ? min(1, max(0, (CGFloat(-offset) - fadeStart) / max(fadeEnd - fadeStart, 1)))
                    : 0
                // A point is below what the eye reads. Writing state on every pixel of a scroll
                // is what made the old bar stutter.
                guard abs(next - shown) > 0.005 else { return }
                shown = next
            }
            .overlay(alignment: .top) { bar }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            ZStack {
                // The name is centred in the bar, and it never takes the whole width: each side
                // keeps a margin, so the way back on a detail page is never covered. A name that
                // does not fit moves through a marquee instead of losing its end. A tab's name is
                // a little slower, because a tab's bar sits at the top of the screen all the time.
                VStack(spacing: 1) {
                    Marquee(
                        speed: showsBack ? 26 : 16,
                        pause: 1.8,
                        rest: showsBack ? 1.2 : 2.2,
                        resetID: title,
                        centred: true
                    ) {
                        Text(title)
                            .font(titleFont)
                            .foregroundColor(Theme.textPrimary)
                    }
                    .frame(height: showsBack ? 19 : 20)

                    if showsBack, let subtitle, !subtitle.isEmpty {
                        Marquee(speed: 20, pause: 1.8, rest: 2.0, resetID: subtitle, centred: true) {
                            Text(subtitle)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(Theme.textTertiary)
                        }
                        .frame(height: 13)
                    }
                }
                .padding(.horizontal, showsBack ? 64 : 56)
                .frame(maxWidth: .infinity)
                .opacity(Double(shown))
                // A few points of rise as it settles in, which is the reference's own gesture.
                .offset(y: showsBack ? (1 - shown) * 6 : 0)
                .allowsHitTesting(false)

                if showsBack {
                    HStack(spacing: 0) {
                        backButton
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.gutter)
                }
            }
            .frame(height: barHeight)

            Rectangle()
                .fill(Theme.edge)
                .frame(height: 1 / UIScreen.main.scale)
                .opacity(Double(shown))
                .allowsHitTesting(false)
        }
        // A tab's bar takes no touches: it sits over the top of the screen, where the tab's own
        // controls live, and a transparent strip that swallows taps is a bug. A detail page's bar
        // takes touches only on its button.
        .allowsHitTesting(showsBack)
        .background(
            StickyBarBackdrop(strength: 0.55, opacity: Double(shown))
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        )
    }

    /// The way back. White over the photograph, ink over the bar, and a translucent circle behind
    /// it only while there is no bar yet.
    private var backButton: some View {
        Button {
            presentation.wrappedValue.dismiss()
        } label: {
            ZStack {
                Image(systemName: "chevron.left")
                    .foregroundColor(.white)
                    .opacity(Double(1 - shown))
                Image(systemName: "chevron.left")
                    .foregroundColor(Theme.textPrimary)
                    .opacity(Double(shown))
            }
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 34, height: 34)
            .background(
                Circle().fill(Color.black.opacity(0.34 * Double(1 - shown)))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityLabel("Back")
    }
}

/// The sticky title on detail pages. Off: the page keeps its back control, and the name, the
/// bar and its divider never appear. Set to true to bring the bar back.
enum StickyTitles {
    static let enabled = false
}

extension View {
    /// A detail page's bar. Attach to the page's `ScrollView`, with `StickyScrollTracker(space:)`
    /// inside its content under the same name.
    ///
    /// The fade numbers should come from `StickyHeroMetrics.fadeRange(for:)` when the page has a
    /// hero, so the bar and the hero's facts share one ramp.
    func prismStickyHeader(
        title: String,
        subtitle: String? = nil,
        space: String,
        fadeStart: CGFloat = 180,
        fadeEnd: CGFloat = 250
    ) -> some View {
        modifier(
            StickyHeaderModifier(
                title: title,
                subtitle: subtitle,
                space: space,
                fadeStart: fadeStart,
                fadeEnd: fadeEnd,
                showsBack: true
            )
        )
    }

    /// A tab's bar: the tab's name, no way back, no touches. The fade is shorter than a page's
    /// because a tab's own title is a single line near the top, not a hero.
    func prismStickyTabHeader(
        title: String,
        space: String,
        fadeStart: CGFloat = 26,
        fadeEnd: CGFloat = 48
    ) -> some View {
        modifier(
            StickyHeaderModifier(
                title: title,
                subtitle: nil,
                space: space,
                fadeStart: fadeStart,
                fadeEnd: fadeEnd,
                showsBack: false
            )
        )
    }
}
