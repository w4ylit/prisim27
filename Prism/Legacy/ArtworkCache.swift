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
    // Concurrent: rows in an album/shelf decode in parallel instead of
    // queueing behind each other (perceived album-open speed).
    private let queue = DispatchQueue(label: "com.custom.prism27.artwork", qos: .userInitiated, attributes: .concurrent)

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

    // MARK: - Palette (fluid background)

    private let paletteCache = NSCache<NSString, NSArray>()

    /// Up to four distinct, dominant colors from the artwork — the fluid
    /// background's color source (a light-weight quantization instead of
    /// one flat average). `completion` runs on the main queue.
    func paletteColors(for image: UIImage, id: UInt64, completion: @escaping ([UIColor]) -> Void) {
        let key = "\(id)_pal" as NSString
        if let cached = paletteCache.object(forKey: key) as? [UIColor] {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        colorQueue.async { [weak self] in
            guard let self = self else { return }
            var picked = Array<UIColor>()

            // Quantize a 16×16 downsample into 32-step RGB bins.
            if let cg = image.cgImage {
                let side = 16
                var pixels = [UInt8](repeating: 0, count: side * side * 4)
                if let ctx = CGContext(
                    data: &pixels,
                    width: side,
                    height: side,
                    bitsPerComponent: 8,
                    bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    ctx.interpolationQuality = .medium
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

                    var bins = [Int: (count: Int, r: Int, g: Int, b: Int)]()
                    for i in stride(from: 0, to: pixels.count, by: 4) {
                        guard pixels[i + 3] > 128 else { continue }
                        let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                        let binKey = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
                        var entry = bins[binKey, default: (0, 0, 0, 0)]
                        entry.count += 1
                        entry.r += r
                        entry.g += g
                        entry.b += b
                        bins[binKey] = entry
                    }

                    let candidates = bins.values
                        .map { (count: $0.count,
                                r: Double($0.r) / Double($0.count),
                                g: Double($0.g) / Double($0.count),
                                b: Double($0.b) / Double($0.count)) }
                        .sorted { $0.count > $1.count }

                    // Greedily keep colors that are far apart so the fluid
                    // background gets genuinely different hues to blend.
                    for candidate in candidates {
                        guard picked.count < 4 else { break }
                        let color = UIColor(
                            red: candidate.r / 255,
                            green: candidate.g / 255,
                            blue: candidate.b / 255,
                            alpha: 1
                        )
                        if picked.allSatisfy({ Self.colorDistance($0, color) > 70 } ) {
                            picked.append(color)
                        }
                    }
                }
            }

            if !picked.isEmpty {
                self.paletteCache.setObject(picked as NSArray, forKey: key)
            }
            DispatchQueue.main.async { completion(picked) }
        }
    }

    private static func colorDistance(_ a: UIColor, _ b: UIColor) -> CGFloat {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return 0 }
        let dr = (r1 - r2) * 255, dg = (g1 - g2) * 255, db = (b1 - b2) * 255
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}
