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
        let (enabled, muxedOn) = await MainActor.run { (PortSwitches.shared.swiftyTube, PortSwitches.shared.videoMuxed) }
        guard enabled else { return nil }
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
            // The audio-only address: only when the resolver's main address has no picture.
            let mime = result.mimeType.lowercased()
            let audioOnly: (url: URL, mime: String)? = {
                guard !result.hasVideoContent, mime.hasPrefix("audio/mp4") || mime.hasPrefix("audio/m4a"),
                      let url = URL(string: result.streamUrl) else { return nil }
                return (url, result.mimeType)
            }()
            // The muxed address: picture and sound together. Only taken while the Dev toggle is on.
            let muxed: (url: URL, mime: String)? = result.muxedStreamUrl
                .flatMap { URL(string: $0) }
                .map { ($0, "video/mp4") }
            let chosen = muxedOn ? (muxed ?? audioOnly) : audioOnly
            guard let chosen else {
                Trace.mark("video: no \(muxedOn ? "muxed or audio" : "audio-only") address for \(videoID.prefix(8))")
                return nil
            }
            Trace.mark("video: \(chosen.mime.hasPrefix("video") ? "muxed" : "audio-only") for \(videoID.prefix(8))")
            let agent = ClientFallbackChain.youtube.first { $0.client.clientName == result.clientName }?.client.userAgent
                ?? "Mozilla/5.0"
            let format = YouTubeAudio.Format(
                url: chosen.url,
                itag: result.itag,
                mimeType: chosen.mime,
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
