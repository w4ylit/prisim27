import SwiftUI
import UIKit

/// Which colours the background is allowed to take from a record.
///
/// The extractor answered one question — "what are the two most vibrant colours in this
/// picture?" — and the player painted with them whatever they were. A pastel sleeve
/// arrived as two washed pastels, a black one as two shadows: the same question, two
/// answers that both look like the wrong one. This is the switch that lets the other
/// answers be tried on a real screen instead of being argued about in a comment.
enum PaletteSource: Int, CaseIterable, Identifiable {
    /// The record's own hue, pulled down until a dark player can sit on it.
    case darkTint = 0
    /// The two most vibrant colours, as the extractor always returned them.
    case vibrant = 1
    /// The heaviest colour clusters in the picture, dark to light.
    case dominant = 2
    /// Six tones across the record's range, so the backdrop has somewhere to travel.
    case spread = 3
    /// The vibrant pair first, then the heaviest clusters: the accent from the first, the
    /// dominant tones from the second.
    case combined = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .darkTint: return "Dark tint"
        case .vibrant: return "Vibrant pair"
        case .dominant: return "Dominant"
        case .spread: return "Wide spread"
        case .combined: return "Vibrant + dominant"
        }
    }

    var detail: String {
        switch self {
        case .darkTint: return "the record's hue at 0.06–0.30"
        case .vibrant: return "its two most saturated pixels"
        case .dominant: return "up to six heaviest clusters"
        case .spread: return "six tones across the range"
        case .combined: return "the vibrant pair, then the heaviest clusters"
        }
    }

    static var current: PaletteSource {
        PaletteSource(rawValue: DevOptions.shared.paletteSource) ?? .dominant
    }
}

/// The colours one record offers the player, by whichever source the workbench is set to.
///
/// Cached nowhere on purpose: this runs once per track change, and every source it can
/// reach is already cached underneath (`DominantColors`, `ArtworkCache`).
enum ArtworkPalette {
    static func colors(for artwork: Data?, key: String) -> [Color] {
        guard let artwork = artwork else { return LocalPlayer.fallbackPalette }
        switch PaletteSource.current {
        case .vibrant:
            return vibrant(artwork)
        case .dominant:
            return DominantColors.set(for: artwork, key: key)
        case .spread:
            return spread(DominantColors.set(for: artwork, key: key))
        case .darkTint:
            return darkTint(DominantColors.set(for: artwork, key: key))
        case .combined:
            // Vibrant first: the accent is the brightest colour, and the vibrant pair is where
            // the accents come from. Dominant after it: the tones the record is mostly made of.
            return vibrant(artwork) + DominantColors.set(for: artwork, key: key)
        }
    }

    // MARK: - Sources

    private static func vibrant(_ artwork: Data) -> [Color] {
        guard let image = UIImage(data: artwork) else { return LocalPlayer.fallbackPalette }
        // The extractor is a `UIImage` extension, not a `CGImage` one — the donor kept the
        // whole pipeline on the decoded image.
        return image.prismDominantColors()
    }

    /// Four steps of one dark tone. Not "the palette made dark" — the point is that the
    /// backdrop is the record's colour, so the panel above it can stay black.
    private static func darkTint(_ colors: [Color]) -> [Color] {
        let sorted = colors.sorted { luminance($0) < luminance($1) }
        guard !sorted.isEmpty else { return LocalPlayer.fallbackPalette }
        // The middle of the set carries the record's colour without being its loudest
        // pixel or its shadow.
        let seed = sorted[sorted.count / 2]
        return [0.06, 0.12, 0.20, 0.30].map { scaled(seed, to: CGFloat($0)) }
    }

    /// Six tones, each borrowing the hue of whichever cluster in the picture is nearest
    /// that level of light. This is the "extended palette": a background with somewhere
    /// to move rather than two shades of one colour.
    private static func spread(_ colors: [Color]) -> [Color] {
        let sorted = colors.sorted { luminance($0) < luminance($1) }
        guard sorted.count >= 2 else { return darkTint(sorted) }
        let levels: [CGFloat] = [0.10, 0.22, 0.36, 0.52, 0.68, 0.84]
        return levels.map { level in
            let nearest = sorted.min {
                abs(luminance($0) - level) < abs(luminance($1) - level)
            } ?? sorted[0]
            return scaled(nearest, to: level)
        }
    }

    // MARK: - Colour maths

    /// The colour at a given luminance. Downwards that is a scale of its channels;
    /// upwards it has to be mixed towards white, because multiplying a dark hue until it
    /// is bright simply clips it to nothing.
    private static func scaled(_ color: Color, to target: CGFloat) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b

        guard lum > 0.002 else { return Color(white: Double(target)) }
        if target <= lum {
            let scale = target / lum
            return Color(
                red: Double(r * scale),
                green: Double(g * scale),
                blue: Double(b * scale)
            )
        }

        var low: CGFloat = 0, high: CGFloat = 1
        for _ in 0..<24 {
            let t = (low + high) / 2
            let mixed = 0.2126 * (r + (1 - r) * t)
                + 0.7152 * (g + (1 - g) * t)
                + 0.0722 * (b + (1 - b) * t)
            if mixed < target { low = t } else { high = t }
        }
        let t = (low + high) / 2
        return Color(
            red: Double(r + (1 - r) * t),
            green: Double(g + (1 - g) * t),
            blue: Double(b + (1 - b) * t)
        )
    }

    private static func luminance(_ color: Color) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
