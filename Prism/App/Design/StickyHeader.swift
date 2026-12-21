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
/// The picture is pinned: the page travels under it, so a page feels like it has a photograph
/// rather than a banner, and the gradient over it is the one from the reference — five stops
/// whose opacities are already dark at rest, so the name is legible on any cover. The collapse
/// is published as a preference rather than through a binding because it is computed during
/// layout, and writing state during layout is how a view ends up redrawing itself forever.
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
            // Pulling down grows the picture rather than opening a gap above it.
            let stretch = max(0, minY)
            // The hand-off, in points rather than in fractions of the hero: the facts start
            // leaving 140 points before the hero's own bottom edge reaches the bar and have
            // gone by 75. The numbers come from the reference the owner sent, where the same
            // two constants are written in the same two places — that is what makes the title
            // and the bar meet instead of one disappearing before the other arrives.
            let startFade = height - 140
            let endFade = height - 75
            let progress = max(0, min(1, (-minY - startFade) / max(1, endFade - startFade)))

            ZStack(alignment: .bottomLeading) {
                Theme.background

                Color.clear
                    .overlay {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                // The photograph is pinned to the top of the screen while the
                                // page travels under it, so the name reads as riding the
                                // picture rather than sliding across a banner.
                                .offset(y: minY < 0 ? -minY : 0)
                        }
                    }
                    .clipped()

                // The reference gradient: the picture at the top, the page's colour at the
                // bottom, and enough black in between that white type reads on a pale cover.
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

                // The facts travel with the page at the page's speed and fade on the same
                // ramp the bar fades in on, which is what makes the two look like one thing
                // moving rather than two things cross-fading.
                content
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 14)
                    .opacity(Double(max(0, 1 - progress * 1.15)))
            }
            .frame(width: proxy.size.width, height: proxy.size.height + stretch)
            .offset(y: minY > 0 ? -minY : 0)
            .preference(key: HeroCollapseKey.self, value: progress)
        }
        .frame(height: height)
    }
}

extension View {
    /// Reads the hero's collapse: 0 at rest, 1 once the facts have gone.
    func onHeroCollapse(_ action: @escaping (CGFloat) -> Void) -> some View {
        onPreferenceChange(HeroCollapseKey.self) { action($0) }
    }
}

/// The bar a page wears once its hero has gone: back on the left, the name after it, the
/// material behind all three fading in with the scroll.
///
/// Two things here are the owner's, and both were wrong before. The **back button is always
/// there** — at the top of the page it is a white chevron in a translucent black circle over the
/// photograph, and it does not wait for the bar to arrive, because a page you cannot leave at the
/// top is a page with no back button. And the name is **the same size and weight as the chevron
/// reads**, 16 points bold, so the bar is one line of text rather than a glyph above a label.
struct StickyPageBar: View {
    let title: String
    /// The hero's own progress, 0 at rest. No second ramp: the hero already decided when the
    /// name leaves, and this follows it.
    let collapse: CGFloat
    var onBack: () -> Void

    private var shown: CGFloat {
        min(1, max(0, collapse))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(shown > 0.6 ? Theme.textPrimary : .white)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(Color.black.opacity(0.34 * (1 - shown)))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressShrinkStyle())
                .accessibilityLabel("Back")

                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                    .opacity(Double(shown))
                    // A few points of rise as it arrives, which is the reference's own
                    // gesture: the name settles into the bar instead of appearing in it.
                    .offset(y: (1 - shown) * 6)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.gutter)
            .frame(height: 48)

            Rectangle()
                .fill(Theme.edge)
                .frame(height: 1)
                .opacity(Double(shown))
        }
        .background(
            ZStack {
                if Glass.enabled {
                    GlassSurface(radius: 0, tint: Theme.background, strength: 0.55)
                } else {
                    Theme.background.opacity(0.96)
                }
            }
            .opacity(Double(shown))
        )
        .animation(.easeOut(duration: 0.12), value: shown)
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
