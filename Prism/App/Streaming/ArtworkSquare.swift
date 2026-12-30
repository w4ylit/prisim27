import UIKit

/// The cover for a track, as the player and the rows use it: the largest picture the source
/// offers, cropped to a square from its centre.
///
/// The old path squashed every picture into a square, so a 16:9 still came out distorted,
/// and it kept 500 points of detail, which is soft behind a full-height backdrop. This keeps
/// the proportions and renders at `side` pixels.
enum ArtworkSquare {
    /// The stored square's side, by the Settings quality. Metrolist's canonical artwork is 1200;
    /// the highest setting keeps 2000 so a 2400 source is not thrown away on the way in.
    static func side(for quality: ArtworkQuality) -> CGFloat {
        quality == .highest ? 2000 : 1200
    }

    /// The disk key of a cover: the picture's address and the quality it is made at. Shared by the
    /// fetch and by the queue's priority list, so both name the same file.
    static func cacheKey(for url: URL, quality: ArtworkQuality = .current) -> String {
        url.absoluteString + "|" + quality.rawValue
    }

    /// Downloads a picture and returns it square.
    ///
    /// A YouTube still is tried largest first. `hqdefault` and `sddefault` have black bars
    /// built into the picture, so the bar-free `mqdefault` is the fallback before the one the
    /// search answered with. A size that does not exist answers 404 and is skipped.
    ///
    /// `role` says why the picture is wanted. A `.visible` cover is one the listener is looking at,
    /// and it moves to the top of the cache's priority list. A `.queued` one is prefetched and is
    /// ranked by the queue (see `CoverPriority`).
    static func fetch(_ url: URL, role: CoverRole = .visible) async -> Data? {
        let quality = ArtworkQuality.current
        let key = cacheKey(for: url, quality: quality)
        if role == .visible { CoverPriority.sawCover(key) }
        if let cached = ContentCache.covers.data(for: key) { return cached }
        let fetched = await download(url, quality: quality)
        if let fetched { ContentCache.covers.store(fetched, for: key) }
        return fetched
    }

    private static func download(_ url: URL, quality: ArtworkQuality) async -> Data? {
        for candidate in candidates(for: url, quality: quality) {
            // A cached cover is used even after its server's freshness has run out, so covers that were
            // seen once are not downloaded again when the queue or a page reopens.
            guard let (data, response) = try? await URLSession.shared.data(
                for: URLRequest(url: candidate, cachePolicy: .returnCacheDataElseLoad)
            ),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data)
            else { continue }
            // Never smaller than the picture it came from (up to 2400): the stored copy used
            // to drop to 1000 or 1200 and looked softer than the search picture it replaced.
            let shorter = min(image.size.width, image.size.height)
            guard let cropped = square(image, side: max(side(for: quality), min(shorter, 2400))) else { continue }
            return cropped
        }
        return nil
    }

    /// The pictures to try, in order: for a YouTube still, `maxresdefault`, then `mqdefault`,
    /// then the URL as given. Anything else is tried once.
    static func candidates(for url: URL, quality: ArtworkQuality = .normal) -> [URL] {
        // Search artwork: exactly the picture the search answered with, never a rewrite.
        if quality == .search { return [url] }
        if let sized = googleCandidates(for: url, quality: quality) { return sized }
        // JioSaavn's own covers come at 500 pixels. Highest asks for 1000 first; a size that is
        // not there is refused and the 500 is used, so nothing is lost by asking.
        if quality == .highest, url.absoluteString.contains("500x500") {
            let larger = url.absoluteString.replacingOccurrences(of: "500x500", with: "1000x1000")
            if let bigger = URL(string: larger) { return [bigger, url] }
        }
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

    /// Google-hosted artwork (YouTube Music's `lh3` pictures) carries its size in the URL as
    /// `=w1200-h1200…` or `=s1200`. Highest asks for 2400 first, the largest size Metrolist
    /// requests, and keeps the URL as given when that size does not exist. The other settings
    /// keep the URL unchanged. Returns nil for any other host.
    static func googleCandidates(for url: URL, quality: ArtworkQuality) -> [URL]? {
        let text = url.absoluteString
        guard text.contains("googleusercontent.com") || text.contains("ggpht.com") else { return nil }
        guard quality == .highest else { return [url] }
        var sized: String?
        if let range = text.range(of: "=w[0-9]+-h[0-9]+[^?#]*", options: .regularExpression) {
            sized = text.replacingCharacters(in: range, with: "=w2400-h2400-l90-rj")
        } else if let range = text.range(of: "=s[0-9]+[^?#]*", options: .regularExpression) {
            sized = text.replacingCharacters(in: range, with: "=s2400")
        }
        guard let sized, let big = URL(string: sized) else { return [url] }
        return [big, url]
    }

    /// The image scaled so its shorter side fills the square, then centred. Nothing is stretched.
    static func square(_ image: UIImage, side: CGFloat) -> Data? {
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
        return rendered.jpegData(compressionQuality: 0.95)
    }
}

/// Why a cover is wanted: on screen now, or fetched ahead for the queue.
enum CoverRole {
    case visible
    case queued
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
        ArtworkQuality(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .highest
    }
}
