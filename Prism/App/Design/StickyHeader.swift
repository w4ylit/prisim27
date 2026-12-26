import SwiftUI
import UIKit

/// The headers, in one place.
///
/// - **The bar** every scrolling page wears is in `StickyDetailHeader.swift`: one modifier, used by
///   the tabs and by the detail pages alike.
/// - **The hero** a detail page opens with — a photograph, a sleeve — is `StickyHero` below. It
///   fades its facts on the same ramp the bar fades in on, from `StickyHeroMetrics`.
/// - **The strip over Search** is `StickyTabBar`, which still runs on `TabChrome`. Search's own
///   title sits above its results rather than inside a scroll view, so it has not been moved to
///   the modifier yet.
/// - **A settings key on the top of every screen**, which is also the way into the numbers.

// MARK: - What the screens tell the shell

/// How far the selected tab has scrolled, reported up to the bar that wears its name.
///
/// One number rather than a preference read by the shell: the shell is outside each tab's
/// scroll view, so a preference cannot reach it, and a `GeometryReader` per screen reporting
/// through a shared object is the cheap version of the same thing.
/// Not main-actor isolated on purpose: the scroll readers that call it are plain view
/// modifiers, and a synchronous call into an isolated singleton from one of those is the kind
/// of thing that compiles on one SDK and not the next. Every report comes from a layout pass,
/// which is the main thread anyway.
final class TabChrome: ObservableObject {
    static let shared = TabChrome()

    @Published private(set) var depth: CGFloat = 0
    private var tab: ShellTab = .home

    /// Which screen's depth matters. Called when the tab changes: the new tab has its own
    /// scroll position and the bar must not keep the old one's.
    func focus(_ tab: ShellTab) {
        guard self.tab != tab else { return }
        self.tab = tab
        depth = 0
    }

    func report(_ value: CGFloat, for tab: ShellTab) {
        guard tab == self.tab else { return }
        let clamped = max(0, min(600, value))
        // A point is below what the eye reads and above the noise of a rubber band.
        guard abs(clamped - depth) > 1 else { return }
        depth = clamped
    }
}

private struct ScrollDepthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

extension View {
    /// Publishes how far this scroll content has travelled, for `TabChrome` and the tab bar.
    /// Applied to the content *inside* a scroll view: the reader rides with the content, so
    /// its global origin moves as the scroll view does.
    func reportsScrollDepth(_ tab: ShellTab) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ScrollDepthKey.self,
                    value: -proxy.frame(in: .global).minY
                )
            }
        )
        .onPreferenceChange(ScrollDepthKey.self) { depth in
            TabChrome.shared.report(depth, for: tab)
        }
    }
}

// MARK: - The strip over Search

/// The strip over Search, for as long as Search's title sits outside its scroll view.
///
/// It is laid out the way UIKit lays out a navigation bar: a 44-point row with the title centred in
/// the system's semibold 17, a material behind it, and a hairline under it that appears as the
/// content passes beneath. Nothing here is tappable: it is a label, and a label that swallows taps
/// is a bug.
struct StickyTabBar: View {
    let title: String
    let depth: CGFloat

    /// Follows the scroll one-to-one, with no animation of its own: the scroll already drives it.
    private var shown: CGFloat {
        min(1, max(0, (depth - 26) / 22))
    }

    var body: some View {
        Text(title)
            .font(NativeBar.titleFont)
            .foregroundColor(Theme.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, NativeBar.sideInset)
            .frame(maxWidth: .infinity)
            .frame(height: NativeBar.height)
            .opacity(Double(shown))
            .background(StickyBarBackdrop(opacity: Double(shown)).ignoresSafeArea(edges: .top))
            .allowsHitTesting(false)
    }
}

/// The measures a navigation bar uses, in one place, so the search strip and the detail bars match.
enum NativeBar {
    /// UIKit's standard navigation bar content height.
    static let height: CGFloat = 44
    /// Room kept free on each side of a centred title, for a back control or a balancing margin.
    static let sideInset: CGFloat = 64
    /// The system's semibold body size for a navigation title.
    static let titleFont = Font.system(size: 17, weight: .semibold)
}

// MARK: - The hero that collapses

/// The numbers a hero and its bar share, in one place, so that no page writes them twice.
///
/// A hero of height `h` fades its facts from `h - fadeLead` to `h - fadeTrail` points of scroll,
/// and the bar fades in over exactly that range. Pages call `fadeRange(for:)` and pass the two
/// results to `prismStickyHeader`, so the name and the bar meet on one curve.
enum StickyHeroMetrics {
    static let fadeLead: CGFloat = 140
    static let fadeTrail: CGFloat = 75

    static func fadeRange(for height: CGFloat) -> (start: CGFloat, end: CGFloat) {
        (start: height - fadeLead, end: height - fadeTrail)
    }
}

struct StickyHero<Content: View>: View {
    let image: UIImage?
    /// What the gradient lands on before the page's background.
    let tint: Color
    let height: CGFloat
    /// The coordinate space of the page's scroll view.
    let space: String
    /// Where the content sits in the picture. Artists keep their name at the foot; an album's
    /// record sits near the top, under the bar, the way the catalogue draws it.
    let alignment: Alignment
    let content: Content

    init(
        image: UIImage?,
        tint: Color,
        height: CGFloat,
        space: String,
        alignment: Alignment = .bottomLeading,
        @ViewBuilder content: () -> Content
    ) {
        self.image = image
        self.tint = tint
        self.height = height
        self.space = space
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            let minY = proxy.frame(in: .named(space)).minY
            // Pulling down grows the picture rather than opening a gap above it.
            let stretch = max(0, minY)
            let range = StickyHeroMetrics.fadeRange(for: height)
            let progress = max(0, min(1, (-minY - range.start) / max(1, range.end - range.start)))

            ZStack(alignment: alignment) {
                Theme.background

                Color.clear
                    .overlay {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                // The photograph is pinned to the top of the screen while the
                                // page travels under it, so the name reads as riding the
                                // picture rather than sliding across a banner. The offset stops
                                // at the hero's own height: past that the picture is off the
                                // bottom of its own frame anyway, and an unbounded offset is
                                // work done for nothing.
                                .offset(y: minY < 0 ? min(height, -minY) : 0)
                        }
                    }
                    .clipped()

                // The fade: the picture settles into the page's colour and then into the background
                // along a smooth curve, not in four hard steps. The tint is strongest mid-way and
                // gone at the top and the bottom, so the cover never meets the black in a line.
                ZStack {
                    LinearGradient(
                        stops: StickyHeroFade.tintStops(tint),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    LinearGradient(
                        stops: StickyHeroFade.backgroundStops(Theme.background),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                // The facts travel with the page at the page's speed and fade on the same
                // ramp the bar fades in on, which is what makes the two look like one thing
                // moving rather than two things cross-fading.
                content
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, alignment.vertical == .bottom ? 14 : 0)
                    .opacity(Double(max(0, 1 - progress * 1.15)))
            }
            .frame(width: proxy.size.width, height: proxy.size.height + stretch)
            .offset(y: minY > 0 ? -minY : 0)
        }
        .frame(height: height)
    }
}

// MARK: - Bits

/// The interactive edge-swipe back gesture, which a hidden navigation bar takes away.
///
/// Every page here draws its own bar, and `navigationBarHidden(true)` disables the swipe that a
/// pushed screen is supposed to keep. Re-enabling it means giving the navigation controller's
/// recogniser a delegate, and that delegate has to answer one question: is there anything to pop?
/// At the root of a stack there is not, and a recogniser that begins there is what freezes the
/// navigation stack.
///
/// The delegate is a single shared gate rather than a coordinator per page. UIKit holds a
/// gesture's delegate weakly, so a coordinator owned by the page that set it dies with that page
/// — and the recogniser is back to having no delegate, which is the freeze.
private final class PopGate: NSObject, UIGestureRecognizerDelegate {
    static let shared = PopGate()

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // The recogniser's view is the navigation controller's own view, and that view's next
        // responder is the controller.
        let navigation = recognizer.view?.next as? UINavigationController
        return (navigation?.viewControllers.count ?? 0) > 1
    }
}

struct PopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> PopGestureController {
        PopGestureController()
    }

    func updateUIViewController(_ controller: PopGestureController, context: Context) {
        controller.enableSwipeBack()
    }
}

/// Hands the navigation controller its swipe-back gesture. Set once, on the first build, it was lost when
/// the page was not yet in the stack, or when the stack reset the gesture afterwards. So it is set again
/// whenever the page appears or moves.
final class PopGestureController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        enableSwipeBack()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        enableSwipeBack()
    }

    func enableSwipeBack() {
        if !attach() {
            // Not in the stack yet: try again once the stack has settled.
            DispatchQueue.main.async { [weak self] in _ = self?.attach() }
        }
    }

    @discardableResult
    private func attach() -> Bool {
        guard let navigation = navigationController ?? parent?.navigationController,
              let gesture = navigation.interactivePopGestureRecognizer else { return false }
        gesture.delegate = PopGate.shared
        gesture.isEnabled = true
        return true
    }
}

extension View {
    /// Restores the swipe-back gesture on a page that draws its own bar.
    func keepsSwipeBack() -> some View {
        background(
            PopGestureEnabler()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}

/// The little circle at the top of a screen: settings, and behind it the numbers.
struct SettingsGear: View {
    @EnvironmentObject private var app: AppState
    var size: CGFloat = 30

    var body: some View {
        Button {
            app.showSettings = true
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundColor(Theme.textSecondary)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.panel))
                .overlay(Circle().strokeBorder(Theme.edge, lineWidth: 1))
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityLabel("Settings")
    }
}

/// The hero fade as smooth ramps. Each stop is sampled from a smoothstep, so the change in
/// brightness has no edge the eye can find.
enum StickyHeroFade {
    private static let steps = 16

    static func backgroundStops(_ background: Color) -> [Gradient.Stop] {
        (0...steps).map { index in
            let t = Double(index) / Double(steps)
            let ramp = max(0, min(1, (t - 0.30) / 0.70))
            let eased = ramp * ramp * (3 - 2 * ramp)
            return Gradient.Stop(color: background.opacity(eased), location: CGFloat(t))
        }
    }

    static func tintStops(_ tint: Color) -> [Gradient.Stop] {
        (0...steps).map { index in
            let t = Double(index) / Double(steps)
            // A bell across the lower half: nothing at the top, the most at about 0.6, gone by 1.
            let bell = sin(.pi * max(0, min(1, (t - 0.15) / 0.85)))
            return Gradient.Stop(color: tint.opacity(0.42 * bell), location: CGFloat(t))
        }
    }
}
