import SwiftUI
import UIKit

/// The headers, in one place.
///
/// Three things the owner asked for, and they are the same idea at three sizes:
///
/// - **A bar over every tab** that stays put while the screen scrolls under it. The tab
///   screens already drew their own large titles; this adds the strip that appears once the
///   title has gone, so you never lose track of where you are.
/// - **A page hero that collapses.** An artist's photograph, an album's sleeve, a playlist's
///   cover: it fills the top, and as it scrolls away a bar takes its place with the name and a
///   way back. This is the shape of `Learnin-IOS/StickyHeader` — the picture pinned under a
///   gradient whose opacity follows the scroll — rebuilt on iOS 15's APIs and on this app's
///   own type.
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

// MARK: - The bar over the tabs

/// The strip that appears at the top of a tab once its own title has scrolled away.
///
/// Transparent at rest — so the screens keep their own large titles — and a glass bar with the
/// tab's name once the content is under it. Nothing here is tappable: it is a label, and a
/// label that swallows taps is a bug.
struct StickyTabBar: View {
    let title: String
    let depth: CGFloat

    private var shown: CGFloat {
        min(1, max(0, (depth - 26) / 22))
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(Theme.title(15))
                .foregroundColor(Theme.textPrimary)
                .opacity(shown)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: 40)
        .background(
            ZStack {
                if Glass.enabled {
                    GlassSurface(radius: 0, tint: Theme.background, strength: 0.5)
                } else {
                    Theme.background.opacity(0.96)
                }
            }
            .opacity(shown)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.edge)
                .frame(height: 1)
                .opacity(shown)
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.18), value: shown)
    }
}

// MARK: - The hero that collapses

private struct HeroCollapseKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// A picture at the top of a page that stays with the page, and the fraction of it that has
/// scrolled away.
///
/// The picture is offset by the scroll so it moves at half the speed of the content under it —
/// the parallax that makes a page feel like it has a photograph rather than a banner — and the
/// gradient over it is the one from the reference: five stops whose opacities are already dark
/// at rest, so the name is legible on any cover, and darker as the page scrolls. The collapse
/// fraction is published as a preference rather than through a binding because it is computed
/// during layout, and writing state during layout is how a view ends up redrawing itself
/// forever.
struct StickyHero<Content: View>: View {
    let image: UIImage?
    /// What the gradient lands on before the page's background.
    let tint: Color
    let height: CGFloat
    /// The coordinate space of the page's scroll view.
    let space: String
    let content: Content

    init(
        image: UIImage?,
        tint: Color,
        height: CGFloat,
        space: String,
        @ViewBuilder content: () -> Content
    ) {
        self.image = image
        self.tint = tint
        self.height = height
        self.space = space
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            let minY = proxy.frame(in: .named(space)).minY
            // 1 when the hero is fully scrolled away, 0 at rest.
            // Measured in hero heights: the facts sit at the hero's foot, so the name is
            // nearly gone at around three quarters of one. The bar's ramp is written against
            // that (see `StickyPageBar`), which is what makes the hand-off land in the same
            // place instead of the name vanishing before the bar has arrived.
            let collapse = max(0, min(1, -minY / max(1, height)))

            ZStack(alignment: .bottomLeading) {
                Theme.background

                Color.clear
                    .overlay {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                // The photograph is pinned to the top of the screen while the
                                // page travels under it: the offset cancels the hero's own
                                // movement exactly, so the picture holds still and the name
                                // rides up it.
                                .offset(y: minY < 0 ? -minY : 0)
                        }
                    }
                    .clipped()

                // The reference gradient: five stops of black over the picture, already
                // present before anything is scrolled so the title reads on a pale cover.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: tint.opacity(0.30), location: 0.45),
                        .init(color: tint.opacity(0.62), location: 0.68),
                        .init(color: Theme.background.opacity(0.86), location: 0.86),
                        .init(color: Theme.background, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // The owner's note, exact: the name *moves with the cover*. It used to be
                // slowed down here, which made it drift off in a direction of its own; now it
                // rides the page at the page's speed and goes under the bar the way any other
                // text would.
                content
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 14)
            }
            .frame(width: proxy.size.width, height: proxy.size.height + max(0, minY))
            .offset(y: minY > 0 ? -minY : 0)
            .preference(key: HeroCollapseKey.self, value: collapse)
        }
        .frame(height: height)
    }
}

extension View {
    /// Reads the hero's collapse fraction. Attach to the page, inside its scroll view's
    /// coordinate space.
    func onHeroCollapse(_ action: @escaping (CGFloat) -> Void) -> some View {
        onPreferenceChange(HeroCollapseKey.self) { action($0) }
    }
}

/// The bar a page wears once its hero has gone: back on the left, the name in the middle, the
/// glass behind all three fading in with the scroll.
struct StickyPageBar: View {
    let title: String
    let collapse: CGFloat
    var onBack: () -> Void

    /// The same ramp the hero publishes, read at the place the name disappears: nearly gone
    /// (0.72 of a hero height) into gone (0.88), so the bar is never up while the name is
    /// still comfortably on screen, and is fully up before the name has left.
    private var shown: CGFloat {
        min(1, max(0, (collapse - 0.72) / 0.16))
    }

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    // The owner's rule for this bar: the name and the way back are the same
                    // size and the same weight. Not a glyph in a circle above a label — one
                    // line of bold text, twice.
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter)
        .frame(height: 48)
        .background(
            ZStack {
                if Glass.enabled {
                    GlassSurface(radius: 0, tint: Theme.background, strength: 0.55)
                } else {
                    Theme.background.opacity(0.96)
                }
            }
            .opacity(shown)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.edge)
                .frame(height: 1)
                .opacity(shown)
        }
        .opacity(shown)
        .animation(.easeOut(duration: 0.18), value: shown)
        .allowsHitTesting(shown > 0.4)
    }
}

// MARK: - Bits

/// The interactive edge-swipe back gesture, which a hidden navigation bar takes away.
///
/// Every page here draws its own bar, and `navigationBarHidden(true)` disables the swipe that
/// a pushed screen is supposed to keep. Re-enabling it is a delegate assignment; the view this
/// rides on is zero-sized and does nothing else.
struct PopGestureEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        DispatchQueue.main.async {
            controller.navigationController?.interactivePopGestureRecognizer?.delegate = nil
            controller.navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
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
            Image(systemName: "gearshape.fill")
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
