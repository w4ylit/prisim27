import SwiftUI
import UIKit

/// The top of a page: a picture that runs to both edges, a gradient that lands on the
/// page's own colour, and the page's first facts sitting on the bottom of it.
///
/// One component for both pages, because they are the same idea with different pictures:
/// the artist's photograph sharp and fading to black, the album's cover blurred and fading
/// to its own accent colour.
struct PageHero<Content: View>: View {
    let image: UIImage?
    /// What the gradient lands on before the page's background.
    let tint: Color
    let height: CGFloat
    let content: Content

    init(
        image: UIImage?,
        tint: Color,
        height: CGFloat,
        @ViewBuilder content: () -> Content
    ) {
        self.image = image
        self.tint = tint
        self.height = height
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.background

            // `Color.clear` owns the size and the picture is an overlay on it.
            //
            // This is the fix for the page that broke: a `.fill` image *in* the stack reports
            // an ideal size of its own, so a wide photograph made the stack wider than the
            // screen and pushed everything measured against it — the name, the buttons —
            // off the edge. An overlay cannot affect layout, so the picture can be as large
            // as it likes.
            Color.clear
                .overlay {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .clipped()

            // Three stops, not two: a linear fade from a photograph to black crosses a grey
            // that reads as fog, so the tint is held in the middle before the page colour
            // takes over at the bottom.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: tint.opacity(0.55), location: 0.55),
                    .init(color: Theme.background, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            content
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 14)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

/// A circular icon key: the shape every music app puts under a page's header.
struct RoundIconButton: View {
    let systemImage: String
    var size: CGFloat = 44
    /// Filled is the filled circle — the primary action — and takes the page's accent.
    var filled = false
    var tint: Color = Theme.textPrimary
    var accessibility: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundColor(filled ? Theme.background : tint)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(filled ? tint : Color.white.opacity(0.10))
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            Color.white.opacity(filled ? 0 : 0.18),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(PressShrinkStyle())
        .accessibilityLabel(accessibility ?? systemImage)
    }
}

/// Subscribe, as a capsule. It writes to the account rather than reading from it, which is
/// why it says what Google said when it fails instead of silently doing nothing.
struct SubscribeButton: View {
    let subscribed: Bool
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: subscribed ? "checkmark" : "plus")
                        .font(.system(size: 11, weight: .bold))
                }
                Text(subscribed ? "Subscribed" : "Subscribe")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(subscribed ? Theme.textSecondary : Theme.background)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(subscribed ? Color.white.opacity(0.10) : Color.white)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        Color.white.opacity(subscribed ? 0.18 : 0),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(PressShrinkStyle())
        .disabled(isBusy)
    }
}
