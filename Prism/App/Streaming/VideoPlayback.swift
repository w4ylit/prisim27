import Foundation
import SwiftyTube

/// Playback address for a user-uploaded YouTube video, found by the SwiftyTube resolver.
///
/// Videos use the main YouTube client chain, because a video is not in YouTube Music's catalogue.
/// A video's address is muxed (picture and sound together) or audio only; the player takes the sound
/// from either. A video-only address is refused, since it would play with no sound. Any failure
/// returns nil, and the caller falls back to `YouTubeAudio`.
enum VideoPlayback {
    struct Address {
        let format: YouTubeAudio.Format
        /// The uploader, as the video's own metadata gives it. The artist of a video.
        let author: String?
        let duration: Int?
    }

    static func address(videoID: String) async -> Address? {
        guard await MainActor.run(body: { PortSwitches.shared.swiftyTube }) else { return nil }
        do {
            let request = StreamResolveRequest(
                videoId: videoID,
                chain: ClientFallbackChain.youtube,
                options: .default,
                policy: .playback
            )
            let result = try await StreamFallback.resolveFirstValid(request, using: SwiftyTubeAudio.client)
            guard !result.isLive else {
                Trace.mark("video: live for \(videoID.prefix(8)) not played")
                return nil
            }
            let url: URL
            let mime: String
            if let muxed = result.muxedStreamUrl, let muxedURL = URL(string: muxed) {
                url = muxedURL
                mime = "video/mp4"
            } else if !result.hasVideoContent, let plain = URL(string: result.streamUrl),
                      result.mimeType.lowercased().hasPrefix("audio/mp4") || result.mimeType.lowercased().hasPrefix("audio/m4a") {
                url = plain
                mime = result.mimeType
            } else {
                Trace.mark("video: no playable address for \(videoID.prefix(8))")
                return nil
            }
            let agent = ClientFallbackChain.youtube.first { $0.client.clientName == result.clientName }?.client.userAgent
                ?? "Mozilla/5.0"
            let format = YouTubeAudio.Format(
                url: url,
                itag: result.itag,
                mimeType: mime,
                bitrateKbps: result.bitrate / 1_000,
                client: result.clientName,
                userAgent: agent
            )
            return Address(format: format, author: result.author, duration: result.duration)
        } catch {
            Trace.mark("video: resolver gave nothing for \(videoID.prefix(8)): \(error.localizedDescription.prefix(40))")
            return nil
        }
    }
}
