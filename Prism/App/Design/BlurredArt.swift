import SwiftUI
import UIKit

/// A blurred copy of a cover, made **once** and cached.
///
/// The player used to blur the artwork live at a 48-point radius. The player
/// redraws five times a second — that is the elapsed time — so that blur was
/// recomputed five times a second on the main thread, for a picture that never
/// changes. That is where the stutter came from; not the slider.
enum BlurredArt {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for artwork: Data?, key: String, radius: CGFloat = 18) -> UIImage? {
        guard let artwork else { return nil }
        // The radius is part of the key: turning the workbench slider must produce a
        // new render, not return the old one from the cache.
        let cacheKey = "\(key)-\(Int(radius))" as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached }

        guard let source = UIImage(data: artwork) else { return nil }
        // Small first: a 300pt backdrop does not need a 3000pt source, and the
        // downscale is most of the cost of the blur.
        let side: CGFloat = 220
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let blurred = square.blurred(radius: radius) else { return square }
        cache.setObject(blurred, forKey: cacheKey)
        return blurred
    }
}

private extension UIImage {
    /// Core Image's blur, run off the main thread by the caller once per track.
    func blurred(radius: CGFloat) -> UIImage? {
        guard let cgImage else { return nil }
        let input = CIImage(cgImage: cgImage)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let result = context.createCGImage(output, from: input.extent) else { return nil }
        return UIImage(cgImage: result)
    }
}

extension BlurredArt {
    /// The Full screen backdrop's blur, rendered once per track: the cover at 220 points, blurred
    /// four ways. Order: bottom soft, bottom softer, bottom softest, then the top band under the
    /// status bar. Empty when there is no artwork.
    static func fullscreenBlurs(for artwork: Data?, key: String, scale: Double = 1) -> [UIImage] {
        guard let artwork, let source = UIImage(data: artwork) else { return [] }
        let cacheKey = "fullscreen-\(key)-\(scale)" as NSString
        if let cached = fullscreenCache.object(forKey: cacheKey) as? [UIImage] { return cached }

        // Rendered at 540, not 220: a 220 square blurred and stretched across a phone is soft in a
        // way the sharp cover above it is not. The radii scale with the size so the bands look the same.
        let side: CGFloat = 540
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let images = [15.0, 44, 88, 40].compactMap {
            square.blurred(radius: CGFloat($0 * max(0.05, scale)))
        }
        guard images.count == 4 else { return [] }
        fullscreenCache.setObject(images as NSArray, forKey: cacheKey)
        return images
    }

    private static let fullscreenCache = NSCache<NSString, NSArray>()
}

/// A very slow drift of the backdrop, so the player breathes instead of sitting
/// still. Off by default: it animates a full-screen image forever, which is a
/// different trade from a static blur and belongs behind a switch.
struct SlowDrift: ViewModifier {
    var active: Bool
    @State private var drift = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? 1.12 : 1.04)
            .offset(x: active && drift ? 14 : (active ? -14 : 0),
                    y: active && drift ? -10 : (active ? 10 : 0))
            .animation(
                active
                    ? .easeInOut(duration: 22).repeatForever(autoreverses: true)
                    : .easeOut(duration: 0.4),
                value: drift
            )
            .onAppear { drift = active }
            .onChange(of: active) { on in drift = on }
    }
}
