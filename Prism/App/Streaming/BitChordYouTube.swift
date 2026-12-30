import QuartzCore
import Foundation
import StreamResolution

/// BitChord's YouTube stream resolver, used as it stands (GPL-3.0, see Packages/BitChordStreams).
///
/// It runs first for YouTube Music songs and for videos. Its cipher tier is part of it: when the
/// direct-URL clients refuse, it deciphers the signature itself. When it gives nothing usable, the
/// caller falls through to SwiftyTube and then to `YouTubeAudio`, so a failure here never leaves a
/// song unplayable.
///
/// The resolver is one shared actor. It keeps its own visitor data and cipher cache, as in BitChord.
enum BitChordYouTube {
    /// Wired as BitChord's app wires it: the PoToken provider (its BotGuard token is minted in a web view,
    /// and `prewarm()` pays for it) and the signed-in session. The session is Prism's own cookie header.
    /// The playback ceiling is left at its default (no limit): Prism has no per-network quality setting yet.
    private static let resolver = StreamResolver.standard(
        poTokens: TimedPoTokenProvider(inner: WebViewPoTokenProvider()),
        auth: PrismStreamAuth()
    )

    /// Creates the resolver now, at launch, so it is ready before the add-ons are warmed and its first
    /// song does not pay for it. Safe to call more than once: the resolver is created once.
    static func warm() {
        _ = warmed
    }

    /// Runs once: creates the resolver and pays for its `prewarm()` (the cipher's player script and the visitor
    /// id) in the background, as BitChord does at launch. Without it the first song paid for that setup itself.
    private static let warmed: Void = {
        _ = resolver
        Task.detached(priority: .utility) {
            let began = CACurrentMediaTime()
            await resolver.prewarm()
            Trace.mark("bitchord prewarm \(Int((CACurrentMediaTime() - began) * 1000)) ms")
        }
    }()

    /// A playable audio address for `videoID`, in the shape the rest of the streaming code expects.
    /// Nil on any failure, and nil while the Dev switch is off.
    static func format(videoID: String) async -> YouTubeAudio.Format? {
        guard await MainActor.run(body: { PortSwitches.shared.bitChordStreams }) else { return nil }
        let began = CACurrentMediaTime()
        do {
            let stream = try await resolver.resolve(videoID)
            let ms = Int((CACurrentMediaTime() - began) * 1000)
            Trace.mark("bitchord: \(stream.profileId) itag \(stream.itag) for \(videoID.prefix(8)) in \(ms) ms")
            return YouTubeAudio.Format(
                url: stream.url,
                itag: stream.itag,
                mimeType: stream.mimeType,
                bitrateKbps: stream.kbps,
                client: stream.profileId,
                userAgent: stream.mediaHeaders["User-Agent"] ?? "Mozilla/5.0"
            )
        } catch {
            let ms = Int((CACurrentMediaTime() - began) * 1000)
            Trace.mark("bitchord: no address for \(videoID.prefix(8)) after \(ms) ms: \(error.localizedDescription.prefix(80))")
            return nil
        }
    }
}
