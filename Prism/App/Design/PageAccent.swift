import SwiftUI
import UIKit

/// The colour a page takes from its cover.
///
/// The player asks a record for a palette; a page asks it for one colour, and the answer
/// has to be bright enough to be an accent rather than a shade of the artwork's own
/// background. The bytes are fetched once and the answer is kept, because the cover is
/// already in the URL cache — this only reads its pixels.
enum PageAccent {
    private static let cache = NSCache<NSString, UIColor>()

    static func color(for url: URL?) async -> Color? {
        guard let url else { return nil }
        let key = url.absoluteString as NSString
        if let cached = cache.object(forKey: key) { return Color(cached) }
        guard let data = await PageArtwork.data(for: url) else { return nil }
        guard let color = pick(from: DominantColors.set(for: data, key: url.absoluteString)) else {
            return nil
        }
        cache.setObject(UIColor(color), forKey: key)
        return color
    }

    /// The same answer for a cover the library already holds: the bytes are in memory, so
    /// only the pixels are read. Keyed apart from the URL cache so a local album and a
    /// catalogue album of the same name cannot answer for each other.
    static func color(for data: Data, key: String) -> Color? {
        let cacheKey = ("data:" + key) as NSString
        if let cached = cache.object(forKey: cacheKey) { return Color(cached) }
        guard let color = pick(from: DominantColors.set(for: data, key: key)) else { return nil }
        cache.setObject(UIColor(color), forKey: cacheKey)
        return color
    }

    /// Whether a glyph the colour of the app's background could sit on this. Below the line
    /// the key is drawn white instead, because a dark accent with dark type on it is a
    /// button that is not there.
    static func isReadable(_ color: Color) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.42
    }

    /// The most saturated cluster, as long as it is bright enough to be a colour rather
    /// than the black a sleeve's edges are made of. A grey cover has no accent to give, and
    /// the page falls back to the app's own.
    static func pick(from palette: [Color]) -> Color? {
        var best: (color: Color, score: CGFloat)?
        for color in palette {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            let highest = max(r, max(g, b))
            let lowest = min(r, min(g, b))
            let saturation = highest <= 0.001 ? 0 : (highest - lowest) / highest
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            guard luminance > 0.16 else { continue }
            let score = saturation * 0.8 + min(luminance, 0.7) * 0.4
            if best == nil || score > best!.score { best = (color, score) }
        }
        return best?.color
    }
}

/// A remote cover, as bytes and as a blurred copy.
enum PageArtwork {
    /// The bytes behind a cover, through the URL cache the app already fills.
    static func data(for url: URL?) async -> Data? {
        guard let url else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return nil
        }
        return data
    }

    /// The blurred copy. `BlurredArt` caches by key and radius, so this is one render per
    /// cover rather than one per redraw — the same reason the player stopped blurring live.
    static func blurred(_ data: Data, key: String, radius: CGFloat) -> UIImage? {
        BlurredArt.image(for: data, key: key, radius: radius)
    }

    /// A hero-sized copy. The catalogue hands out up to 1200×1200 for a band 340 points
    /// tall; decoding that at full size is several megabytes held for a picture that is
    /// already wider than the screen.
    static func image(_ data: Data, maxSide: CGFloat = 640) -> UIImage? {
        guard let source = UIImage(data: data) else { return nil }
        let longest = max(source.size.width, source.size.height)
        guard longest > maxSide, longest > 0 else { return source }
        let scale = maxSide / longest
        let size = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
