import UIKit

/// The cover for a track, as the player and the rows use it: the largest picture the source
/// offers, cropped to a square from its centre.
///
/// The old path squashed every picture into a square, so a 16:9 still came out distorted,
/// and it kept 500 points of detail, which is soft behind a full-height backdrop. This keeps
/// the proportions and renders at `side` pixels.
enum ArtworkSquare {
    static let side: CGFloat = 1000

    /// Downloads a picture and returns it square.
    ///
    /// A YouTube still is tried largest first. `hqdefault` and `sddefault` have black bars
    /// built into the picture, so the bar-free `mqdefault` is the fallback before the one the
    /// search answered with. A size that does not exist answers 404 and is skipped.
    static func fetch(_ url: URL) async -> Data? {
        for candidate in candidates(for: url, quality: ArtworkQuality.current) {
            guard let (data, response) = try? await URLSession.shared.data(from: candidate),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data),
                  let square = square(image)
            else { continue }
            return square
        }
        return nil
    }

    /// The pictures to try, in order: for a YouTube still, `maxresdefault`, then `mqdefault`,
    /// then the URL as given. Anything else is tried once.
    static func candidates(for url: URL, quality: ArtworkQuality = .normal) -> [URL] {
        // Search artwork: exactly the picture the search answered with, never a rewrite.
        if quality == .search { return [url] }
        let text = url.absoluteString
        let stills = ["maxresdefault", "sddefault", "hqdefault", "mqdefault", "hq720"]
        guard text.contains("ytimg.com/vi"),
              let name = stills.first(where: { text.contains("/" + $0 + ".") })
        else { return [url] }
        func still(_ target: String) -> URL? {
            URL(string: text.replacingOccurrences(of: "/" + name + ".", with: "/" + target + "."))
        }
        switch quality {
        case .search:
            return [url]
        case .normal:
            return [still("maxresdefault"), still("mqdefault"), url].compactMap { $0 }
        case .highest:
            // Every size YouTube keeps, largest first. The first that exists is the biggest
            // picture for this song, and it is kept rather than an upscaled smaller one.
            return ["maxresdefault", "sddefault", "hq720", "hqdefault", "mqdefault"]
                .compactMap { still($0) } + [url]
        }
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

/// How the cover is chosen, from Settings.
///
/// - Search artwork: the picture the search answered with, untouched.
/// - Normal: the largest YouTube still that is bar-free, with the search picture as the fallback.
/// - Highest quality: every YouTube size from the largest down, keeping the first that exists.
enum ArtworkQuality: String, CaseIterable, Identifiable {
    case search
    case normal
    case highest

    static let storageKey = "prism.artworkQuality.v1"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .normal: return "Normal"
        case .highest: return "Highest"
        }
    }

    var detail: String {
        switch self {
        case .search: return "the picture search shows"
        case .normal: return "the largest bar-free still"
        case .highest: return "every size, the biggest that exists"
        }
    }

    static var current: ArtworkQuality {
        ArtworkQuality(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .normal
    }
}
