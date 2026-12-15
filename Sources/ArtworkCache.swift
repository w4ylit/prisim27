import Foundation
import UIKit
import MediaPlayer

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
}
