import Foundation
import QuartzCore
import StreamResolution

/// Wraps the PoToken provider and logs what each step costs and whether it gave a token.
/// The behaviour is the inner provider's, unchanged.
struct TimedPoTokenProvider: StreamPoTokenProvider {
    let inner: StreamPoTokenProvider

    func poToken(videoId: String, visitorData: String) async throws -> StreamPoToken? {
        let began = CACurrentMediaTime()
        do {
            let token = try await inner.poToken(videoId: videoId, visitorData: visitorData)
            Trace.mark("potoken \(token == nil ? "none" : "ok") \(Self.ms(since: began)) ms \(videoId.prefix(8))")
            return token
        } catch {
            Trace.mark("potoken failed \(Self.ms(since: began)) ms \(videoId.prefix(8)): \(error.localizedDescription.prefix(60))")
            throw error
        }
    }

    func close() async {
        await inner.close()
    }

    func prewarm(visitorData: String) async {
        let began = CACurrentMediaTime()
        await inner.prewarm(visitorData: visitorData)
        Trace.mark("potoken prewarm \(Self.ms(since: began)) ms")
    }

    private static func ms(since began: CFTimeInterval) -> Int {
        Int((CACurrentMediaTime() - began) * 1000)
    }
}
