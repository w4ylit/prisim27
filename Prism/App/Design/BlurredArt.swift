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

    static func image(for artwork: Data?, key: String) -> UIImage? {
        guard let artwork else { return nil }
        if let cached = cache.object(forKey: key as NSString) { return cached }

        guard let source = UIImage(data: artwork) else { return nil }
        // Small first: a 300pt backdrop does not need a 3000pt source, and the
        // downscale is most of the cost of the blur.
        let side: CGFloat = 220
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let blurred = square.blurred(radius: 18) else { return square }
        cache.setObject(blurred, forKey: key as NSString)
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
