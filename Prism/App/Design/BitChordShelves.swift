import SwiftUI

// Shelf headings, cards and the hero card, styled after BitChord-iOS
// (Features/Browse/HomeShelves.swift and Features/Collections/CollectionsComponents.swift,
// GPL-3.0). Sizes use the system text styles, so they follow the reader's text size.
// Only the look is copied; the data and the navigation stay Prism's.

/// A shelf's heading with its strapline and an optional "Show all" control.
struct ShelfHeading: View {
    let title: String
    var subtitle: String = ""
    var showAllTitle: String = "Show all"
    var onShowAll: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onShowAll {
                Button(action: onShowAll) {
                    Text(showAllTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Theme.accent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }
}

/// A square card: the cover, then a one-line title and a one-line subtitle.
struct ShelfCard<Cover: View>: View {
    let width: CGFloat
    let title: String
    let subtitle: String
    let cover: Cover

    init(width: CGFloat = 150, title: String, subtitle: String, @ViewBuilder cover: () -> Cover) {
        self.width = width
        self.title = title
        self.subtitle = subtitle
        self.cover = cover()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .padding(.top, 10)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// The lead shelf's big card: artwork filling a 0.92 ratio card, the caption over a dark scrim.
/// `art` receives the side of the square it should draw; the card crops it to its own frame.
struct HeroCard<Art: View>: View {
    let width: CGFloat
    let title: String
    let subtitle: String
    let art: (CGFloat) -> Art

    var body: some View {
        let height = width / 0.92
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Color.clear
            .frame(width: width, height: height)
            .overlay { art(height) }
            .overlay(alignment: .bottomLeading) { caption }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
            .contentShape(shape)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundColor(.white)
                .lineLimit(1)
            if !subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(subtitle)
                    .font(.body)
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
    }
}

/// BitChord's shelf metrics, in points.
enum ShelfMetrics {
    /// SHELF_CARD_WIDTH.
    static let cardWidth: CGFloat = 150
    /// The space between cards in a shelf.
    static let cardSpacing: CGFloat = 14
    /// The space under a shelf.
    static let shelfBottom: CGFloat = 26

    /// The hero card is 70% of the screen, never past 320 pt, so the next one peeks in.
    static var heroWidth: CGFloat { min(UIScreen.main.bounds.width * 0.70, 320) }

    /// A track column in the list layout is 88% of the screen's content width, never past 400 pt.
    static var trackColumnWidth: CGFloat { min((UIScreen.main.bounds.width - 2 * Theme.gutter) * 0.88, 400) }
}
