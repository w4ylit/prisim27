import Foundation
import SwiftyTube

/// Playback address for a YouTube Music song, found by the SwiftyTube port's stream resolver.
///
/// Used only while the Dev switch (`PortSwitches.shared.swiftyTube`) is on, and tried before
/// `YouTubeAudio`. Any failure, a live stream, or a format other than MP4 audio returns nil, and the
/// caller goes on with `YouTubeAudio` as before.
enum SwiftyTubeAudio {
    /// One InnerTube client for YouTube Music, built on first use. Nothing is requested until the
    /// Dev switch is on and a song needs an address.
    static let client = InnerTubeClient(config: .music)

    static func format(videoID: String) async -> YouTubeAudio.Format? {
        guard await MainActor.run(body: { PortSwitches.shared.swiftyTube }) else { return nil }
        Trace.mark("swifty: resolving \(videoID.prefix(8))")
        do {
            let result = try await StreamFallback.resolveFirstValid(.playback(videoId: videoID), using: client)
            guard !result.isLive, !result.hasVideoContent else {
                Trace.mark("swifty: skipped live or video for \(videoID.prefix(8))")
                return nil
            }
            // The app plays MP4 audio only, as `YouTubeAudio` does. Anything else goes to that path.
            let mime = result.mimeType.lowercased()
            guard mime.hasPrefix("audio/mp4") || mime.hasPrefix("audio/m4a"),
                  let url = URL(string: result.streamUrl)
            else {
                Trace.mark("swifty: \(result.mimeType.prefix(20)) not used for \(videoID.prefix(8))")
                return nil
            }
            // The address was minted for one client, and that client's User-Agent must be sent with it.
            let agent = ClientFallbackChain.preferred.first { $0.client.clientName == result.clientName }?.client.userAgent
                ?? "Mozilla/5.0"
            return YouTubeAudio.Format(
                url: url,
                itag: result.itag,
                mimeType: result.mimeType,
                bitrateKbps: result.bitrate / 1_000,
                client: result.clientName,
                userAgent: agent
            )
        } catch {
            Trace.mark("swifty: no address for \(videoID.prefix(8)): \(error.localizedDescription.prefix(40))")
            return nil
        }
    }
}
