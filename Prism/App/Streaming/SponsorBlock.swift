import Foundation
import CryptoKit

/// The Playback setting for SponsorBlock. Off until the owner turns it on in Settings > Playback.
enum SponsorBlockSettings {
    static let key = "prism.sponsorBlock.v1"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? false
    }
}

/// Skips the off-topic music segments that SponsorBlock's community has marked on a YouTube video.
/// Ported from Trop (GPL-3.0). Only the `music_offtopic` category is asked for, as Trop does.
/// The lookup sends a four-character hash prefix of the video id, not the id itself.
///
/// Driven by `LocalPlayer.tick()`, which runs on the main thread, so `observe` is not actor-isolated.
/// The fetched segments are written back on the main actor.
final class SponsorBlockSkipper {
    static let shared = SponsorBlockSkipper()

    private struct Segment: Sendable {
        let start: Double
        let end: Double
    }

    private var videoID: String?
    private var segments: [Segment] = []
    private var skipped: Set<Int> = []
    private var cache: [String: [Segment]] = [:]
    private var tasks: [String: Task<[Segment], Never>] = [:]

    private init() {}

    /// Called on every player tick. Seeks past a segment once, when playback reaches it.
    func observe(videoID id: String?, position: TimeInterval, isPlaying: Bool, seek: (TimeInterval) -> Void) {
        guard SponsorBlockSettings.isEnabled, let id else {
            if videoID != nil { reset() }
            return
        }
        if id != videoID {
            reset()
            videoID = id
            load(id)
            return
        }
        guard isPlaying else { return }
        for (index, segment) in segments.enumerated() where !skipped.contains(index) {
            guard position >= segment.start, position < segment.end - 1 else { continue }
            skipped.insert(index)
            seek(segment.end)
            return
        }
    }

    private func reset() {
        videoID = nil
        segments = []
        skipped = []
    }

    private func load(_ id: String) {
        if let known = cache[id] {
            segments = known
            return
        }
        let task = tasks[id] ?? Task { await Self.fetchSegments(videoID: id) }
        tasks[id] = task
        Task { [weak self] in
            let found = await task.value
            await MainActor.run {
                guard let self else { return }
                self.tasks[id] = nil
                if self.cache.count > 64 { self.cache.removeAll(keepingCapacity: true) }
                self.cache[id] = found
                if self.videoID == id { self.segments = found }
            }
        }
    }

    private struct VideoSegments: Decodable {
        struct Raw: Decodable {
            let category: String
            let actionType: String?
            let segment: [Double]
        }
        let videoID: String
        let segments: [Raw]
    }

    private static func fetchSegments(videoID: String) async -> [Segment] {
        let hash = SHA256.hash(data: Data(videoID.utf8)).map { String(format: "%02x", $0) }.joined()
        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(hash.prefix(4))")
        components?.queryItems = [URLQueryItem(name: "categories", value: "[\"music_offtopic\"]")]
        guard let url = components?.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2.5
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let videos = try? JSONDecoder().decode([VideoSegments].self, from: data),
              let video = videos.first(where: { $0.videoID == videoID }) else { return [] }
        return video.segments
            .filter {
                $0.category == "music_offtopic"
                    && ($0.actionType ?? "skip") == "skip"
                    && $0.segment.count == 2
                    && $0.segment[1] > $0.segment[0]
            }
            .map { Segment(start: $0.segment[0], end: $0.segment[1]) }
            .sorted { $0.start < $1.start }
    }
}
