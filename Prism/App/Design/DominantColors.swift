import CoreImage
import SwiftUI
import UIKit

/// The colours a cover actually contains, rather than four guesses derived from two.
///
/// Deriving tones by lifting and warming two samples produced a field that moved
/// without changing: it was the same hue at four brightnesses, which is haze, not depth.
/// This buckets the picture's own pixels and keeps the biggest clusters, so the field is
/// made of colours that are *in* the artwork.
enum DominantColors {
    private static let cache = NSCache<NSString, NSArray>()

    /// Sorted dark → light. Four or fewer when the cover genuinely has fewer.
    static func set(for artwork: Data?, key: String) -> [Color] {
        guard let artwork else { return LocalPlayer.fallbackPalette }
        if let cached = cache.object(forKey: key as NSString) as? [UIColor] {
            return cached.map { Color($0) }
        }
        guard let image = UIImage(data: artwork) else { return LocalPlayer.fallbackPalette }

        let colours = buckets(from: image)
        guard colours.count >= 2 else { return LocalPlayer.fallbackPalette }
        cache.setObject(colours as NSArray, forKey: key as NSString)
        return colours.map { Color($0) }
    }

    /// 24×24 samples, 4 bits per channel, the heaviest buckets kept and separated by
    /// distance so four shades of one blue do not all survive.
    private static func buckets(from image: UIImage) -> [UIColor] {
        let side = 24
        guard let cgImage = image.cgImage else { return [] }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var counts: [UInt32: Int] = [:]
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = pixels[index], g = pixels[index + 1], b = pixels[index + 2], a = pixels[index + 3]
            guard a > 200 else { continue }
            let key = UInt32(r >> 4) << 8 | UInt32(g >> 4) << 4 | UInt32(b >> 4)
            counts[key, default: 0] += 1
        }

        let ranked = counts.sorted { $0.value > $1.value }.prefix(24)
        var kept: [(colour: UIColor, luminance: CGFloat)] = []
        for (key, _) in ranked {
            let r = CGFloat((key >> 8) & 0xF) / 15
            let g = CGFloat((key >> 4) & 0xF) / 15
            let b = CGFloat(key & 0xF) / 15
            let colour = UIColor(red: r, green: g, blue: b, alpha: 1)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            // Keep only buckets that differ from everything kept so far.
            let distinct = kept.allSatisfy { existing in
                let dr = abs(existing.colour.getRedComponents().0 - r)
                let dg = abs(existing.colour.getRedComponents().1 - g)
                let db = abs(existing.colour.getRedComponents().2 - b)
                return dr + dg + db > 0.30
            }
            if distinct { kept.append((colour, luminance)) }
            if kept.count == 6 { break }
        }
        return kept.sorted { $0.luminance < $1.luminance }.map { $0.colour }
    }
}

private extension UIColor {
    func getRedComponents() -> (CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }
}
