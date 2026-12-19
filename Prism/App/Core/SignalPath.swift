import Foundation

/// What is actually happening to the audio on its way to the speaker.
///
/// Crest reports this and, more usefully, reports **why it is not bit-perfect**
/// — "lossy file (decoded, not bit-perfect)", "this output runs at 48 kHz, not
/// 44.1 kHz (resampled)", "DSD file: iOS only plays PCM, so it's converted".
/// A player that only says "Lossless" is telling half the story. This is the
/// whole of it, computed from the file and from what the engine is doing.
struct SignalPath: Equatable {
    let format: String
    let sampleRate: Double
    let bitDepth: Int
    let outputRate: Double
    let lossless: Bool

    /// Plain sentences, in the order a listener would care about them. Empty
    /// means the file reaches the output untouched.
    let blockers: [String]

    var isBitPerfect: Bool { blockers.isEmpty }

    var summary: String {
        guard isBitPerfect else { return blockers[0] }
        return "Bit-perfect · \(rateText(sampleRate)) \(bitDepth)-bit"
    }

    var fullText: String {
        let head = "\(format) \(rateText(sampleRate)) \(bitDepth)-bit"
        guard !blockers.isEmpty else { return head + " · bit-perfect" }
        return ([head] + blockers).joined(separator: "\n")
    }

    static func make(
        track: Track,
        outputRate: Double,
        equalizerActive: Bool,
        replayGainDB: Double?
    ) -> SignalPath {
        var blockers: [String] = []
        let extensionName = track.url.pathExtension.lowercased()

        if ["dsf", "dff"].contains(extensionName) {
            blockers.append("DSD file: iOS only plays PCM, so it's converted")
        } else if !track.isLossless {
            blockers.append("Lossy file, decoded — not bit-perfect")
        }

        if track.bitDepth > 24 {
            blockers.append("\(track.bitDepth)-bit file: wider than the 24 bits a float carries exactly")
        }

        // Only meaningful when both sides are known, and only when they differ
        // by more than a rounding error.
        if outputRate > 0, track.sampleRate > 0, abs(outputRate - track.sampleRate) > 1 {
            blockers.append("Output runs at \(rateText(outputRate)), not \(rateText(track.sampleRate)) — resampled")
        }

        if equalizerActive {
            blockers.append("EQ is active")
        }

        if let gain = replayGainDB, abs(gain) > 0.05 {
            blockers.append(String(format: "ReplayGain %+.1f dB applied", gain))
        }

        return SignalPath(
            format: track.format,
            sampleRate: track.sampleRate,
            bitDepth: track.bitDepth,
            outputRate: outputRate,
            lossless: track.isLossless,
            blockers: blockers
        )
    }

    private static func rateText(_ rate: Double) -> String {
        rate <= 0 ? "unknown" : String(format: "%.1f kHz", rate / 1000)
    }
}
