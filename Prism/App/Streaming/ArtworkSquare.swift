import UIKit

/// The cover for a track, as the player and the rows use it: the largest picture the source
/// offers, cropped to a square from its centre.
///
/// The old path squashed every picture into a square, so a 16:9 still came out distorted,
/// and it kept 500 points of detail, which is soft behind a full-height backdrop. This keeps
/// the proportions and renders at `side` pixels.
enum ArtworkSquare {
    static let side: CGFloat = 1000

    /// Downloads a picture and returns it square. A YouTube still asks for its largest size
    /// first; a size that does not exist falls back to the one the search answered with.
    static func fetch(_ url: URL) async -> Data? {
        var candidates = [url]
        let text = url.absoluteString
        if text.contains("ytimg.com"), text.contains("hqdefault"),
           let largest = URL(string: text.replacingOccurrences(of: "hqdefault", with: "maxresdefault")) {
            candidates.insert(largest, at: 0)
        }
        for candidate in candidates {
            guard let (data, response) = try? await URLSession.shared.data(from: candidate),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data),
                  let square = square(image)
            else { continue }
            return square
        }
        return nil
    }

    /// The image scaled so its shorter side fills the square, then centred. Nothing is stretched.
    static func square(_ image: UIImage) -> Data? {
        let shorter = min(image.size.width, image.size.height)
        guard shorter > 0 else { return nil }
        let scale = side / shorter
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: drawn))
        }
        return rendered.jpegData(compressionQuality: 0.9)
    }
}
