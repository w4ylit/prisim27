import SwiftUI
import UIKit

/// How light a cover is, on average.
///
/// The player's `palette` is the two most *vibrant* colours in the artwork, which is the
/// right question for a background and the wrong one for ink: a pale sleeve with one dark
/// letter still reports a dark tone, and a black sleeve with a neon highlight still
/// reports a bright one. That is why pastel and near-black records were landing on the
/// same ink — the palette was never asked about the picture, only about its loudest two
/// pixels.
///
/// So the decision asks the picture itself. A 16×16 downsample, averaged, computed once
/// per track and cached beside the blur.
enum CoverTone {
    private static let cache = NSCache<NSString, NSNumber>()

    /// 0 (black) … 1 (white), gamma-encoded like the eye reads a thumbnail. Returns 0.5
    /// when there is nothing to measure, which leaves the decision to the palette's own
    /// darkest tone.
    static func meanLuminance(for artwork: Data?, key: String) -> CGFloat {
        guard let artwork = artwork else { return 0.5 }
        if let cached = cache.object(forKey: key as NSString) {
            return CGFloat(cached.doubleValue)
        }
        guard let image = UIImage(data: artwork), let cgImage = image.cgImage else { return 0.5 }

        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.5 }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var total: CGFloat = 0
        var counted = 0
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 200 {
            let r = CGFloat(pixels[index]) / 255
            let g = CGFloat(pixels[index + 1]) / 255
            let b = CGFloat(pixels[index + 2]) / 255
            total += 0.2126 * r + 0.7152 * g + 0.0722 * b
            counted += 1
        }
        guard counted > 0 else { return 0.5 }

        let mean = total / CGFloat(counted)
        cache.setObject(NSNumber(value: Double(mean)), forKey: key as NSString)
        return mean
    }
}
