import SwiftUI

/// The sticky bar every detail page wears, as one modifier.
///
/// A page used to keep its own `@State collapse` and hand it to a bar in an overlay, which worked
/// but put the same twenty lines in three files and made "does this page have a header" a
/// property of whether the author remembered to wire it up. This is the owner's shape: a
/// zero-height tracker goes first inside the scroll content, the modifier reads it, and the bar
/// owns everything else — including the way back, so there is no page where the back button can
/// be forgotten.
///
/// It reads the content's own offset rather than the hero's: a page with no photograph at all —
/// a playlist, a list — gets the same bar from the same code, and the fade is two numbers the
/// page chooses.
///
/// **The back button is always there.** At the top of the page it is a white chevron in a
/// translucent black circle over whatever is behind it; as the bar's material arrives the circle
/// fades away and the chevron turns to the bar's own ink. A page you cannot leave at the top is
/// a page with no back button, which is what the first version was.

private struct DetailScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// Place this as the **first** item inside a detail page's scroll content.
///
/// Zero height, no drawing, one preference: the distance the content has travelled inside the
/// page's own coordinate space. `space` must match the one the modifier was given.
struct StickyScrollTracker: View {
    var space: String

    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: DetailScrollKey.self,
                value: proxy.frame(in: .named(space)).minY
            )
        }
        .frame(height: 0)
        // A reader that can be touched is a reader that eats the first scroll of the page.
        .allowsHitTesting(false)
    }
}

struct StickyDetailHeaderModifier<Trailing: View>: ViewModifier {
    let title: String
    var subtitle: String?
    /// The page's scroll coordinate space. One per page, so a page pushed from a page cannot
    /// read its parent's offset.
    var space: String
    /// The scroll distance at which the name starts going and is fully gone. In points, from the
    /// content's own top — the same two numbers the hero fades its facts on, so the name and the
    /// bar meet instead of one leaving before the other arrives.
    var fadeStart: CGFloat
    var fadeEnd: CGFloat
    var trailing: Trailing

    @Environment(\.presentationMode) private var presentation
    @State private var offset: CGFloat = 0

    private var shown: CGFloat {
        min(1, max(0, (-offset - fadeStart) / max(fadeEnd - fadeStart, 1)))
    }

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: space)
            .onPreferenceChange(DetailScrollKey.self) { offset = $0 }
            .overlay(alignment: .top) { bar }
    }

    private var bar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    presentation.wrappedValue.dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(shown > 0.6 ? Theme.textPrimary : .white)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle().fill(Color.black.opacity(0.34 * (1 - shown)))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressShrinkStyle())
                .accessibilityLabel("Back")

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        // The owner's rule from two batches ago: the name and the way back are
                        // the same size and the same weight — one line of bold text, twice.
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Theme.textPrimary)
                        .lineLimit(1)

                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Theme.textTertiary)
                            .lineLimit(1)
                    }
                }
                .opacity(Double(shown))
                // A few points of rise as it settles in, which is the reference's own gesture.
                .offset(y: (1 - shown) * 6)
                .allowsHitTesting(false)

                Spacer(minLength: 0)

                trailing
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

extension View {
    /// Attach to the page's scroll view, with `StickyScrollTracker(space:)` first inside it.
    ///
    /// Two overloads rather than one with a defaulted `@ViewBuilder` trailing closure: a generic
    /// parameter cannot be inferred from a default argument, so the version with no trailing
    /// content is a plain function and the one with it is generic.
    func prismStickyHeader(
        title: String,
        subtitle: String? = nil,
        space: String,
        fadeStart: CGFloat = 180,
        fadeEnd: CGFloat = 250
    ) -> some View {
        prismStickyHeader(
            title: title,
            subtitle: subtitle,
            space: space,
            fadeStart: fadeStart,
            fadeEnd: fadeEnd
        ) { EmptyView() }
    }

    func prismStickyHeader<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        space: String,
        fadeStart: CGFloat = 180,
        fadeEnd: CGFloat = 250,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        modifier(
            StickyDetailHeaderModifier(
                title: title,
                subtitle: subtitle,
                space: space,
                fadeStart: fadeStart,
                fadeEnd: fadeEnd,
                trailing: trailing()
            )
        )
    }
}
