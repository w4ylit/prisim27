import Foundation
import UIKit
import MediaPlayer
import CoreImage

/// Loads and caches album artwork off the main thread.
///
/// Artwork is decoded on demand (never eagerly for the whole library) and
/// cached by track id + requested pixel size, so scrolling a large library
/// never re-decodes the same image and memory stays bounded under pressure
/// (NSCache evicts automatically).
final class ArtworkCache {
    static let shared = ArtworkCache()

    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "com.custom.prism27.artwork", qos: .userInitiated)

    private init() {
        cache.countLimit = 250
    }

    /// Loads the artwork for `id` at `pointSize` (in points, scaled by the
    /// main screen scale). `completion` is always called on the main queue.
    func image(for item: MPMediaItem, id: UInt64, pointSize: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let scale = UIScreen.main.scale
        let pixels = max(pointSize * scale, 1)
        let key = "\(id)_\(Int(pixels))" as NSString

        if let cached = cache.object(forKey: key) {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        queue.async { [weak self] in
            let size = CGSize(width: pixels, height: pixels)
            let image = item.artwork?.image(at: size)
            if let image = image {
                self?.cache.setObject(image, forKey: key)
            }
            DispatchQueue.main.async { completion(image) }
        }
    }

    // MARK: - Average color (tonal/fluid player backgrounds)

    private let colorCache = NSCache<NSString, UIColor>()
    private let ciContext = CIContext()
    private let colorQueue = DispatchQueue(label: "com.custom.prism27.artwork.color", qos: .utility)

    /// The artwork's average color, cached per track id. `completion` runs
    /// on the main queue; pass a previously loaded image to avoid a second
    /// artwork decode.
    func averageColor(for image: UIImage, id: UInt64, completion: @escaping (UIColor?) -> Void) {
        let key = "\(id)_avg" as NSString
        if let cached = colorCache.object(forKey: key) {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        colorQueue.async { [weak self] in
            guard let self = self else { return }
            var result: UIColor? = nil
            if let ciImage = CIImage(image: image) {
                let filter = CIFilter(name: "CIAreaAverage", parameters: [
                    kCIInputImageKey: ciImage,
                    kCIInputExtentKey: CIVector(cgRect: ciImage.extent),
                ])
                if let output = filter?.outputImage {
                    var pixel = [UInt8](repeating: 0, count: 4)
                    self.ciContext.render(
                        output,
                        toBitmap: &pixel,
                        rowBytes: 4,
                        bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                        format: .RGBA8,
                        colorSpace: CGColorSpaceCreateDeviceRGB()
                    )
                    result = UIColor(
                        red: CGFloat(pixel[0]) / 255.0,
                        green: CGFloat(pixel[1]) / 255.0,
                        blue: CGFloat(pixel[2]) / 255.0,
                        alpha: 1.0
                    )
                }
            }
            if let result = result {
                self.colorCache.setObject(result, forKey: key)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
