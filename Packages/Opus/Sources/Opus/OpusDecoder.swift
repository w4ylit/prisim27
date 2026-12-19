import Foundation
import OpusC

/// A single Opus decoder.
///
/// Deliberately small: one packet in, interleaved float PCM out. Resampling,
/// container parsing and the decision of *where* those samples go are the
/// app's business, not the codec's.
public final class OpusDecoder {
    public enum Failure: Error {
        case couldNotCreate(Int32)
        case decode(Int32)
    }

    public let sampleRate: Int
    public let channels: Int
    private let handle: OpaquePointer

    public init?(sampleRate: Int = 48_000, channels: Int = 2) {
        var error: Int32 = 0
        guard let handle = opus_decoder_create(Int32(sampleRate), Int32(channels), &error) else {
            return nil
        }
        self.handle = handle
        self.sampleRate = sampleRate
        self.channels = channels
    }

    deinit {
        opus_decoder_destroy(handle)
    }

    /// Decodes one packet. `frameSize` is the number of samples per channel the
    /// decoder may produce; 5,760 covers every legal Opus frame at 48 kHz
    /// (120 ms), so ask for that and use however much comes back.
    public func decode(packet: Data, frameSize: Int = 5_760) throws -> [Float] {
        guard !packet.isEmpty else { return [] }
        var output = [Float](repeating: 0, count: frameSize * channels)

        let produced = packet.withUnsafeBytes { raw -> Int32 in
            let bytes = raw.bindMemory(to: UInt8.self).baseAddress
            return opus_decode_float(handle, bytes, Int32(packet.count), &output, Int32(frameSize), 0)
        }

        guard produced > 0 else { throw Failure.decode(produced) }
        return Array(output[0..<Int(produced) * channels])
    }

    /// Decodes a run of packets back to back, which is how a file is played:
    /// the decoder keeps its state, so popping packets in order is correct and
    /// starting a new decoder per packet is not.
    public func decode(packets: [Data], frameSize: Int = 5_760) throws -> [Float] {
        var samples: [Float] = []
        for packet in packets {
            samples.append(contentsOf: try decode(packet: packet, frameSize: frameSize))
        }
        return samples
    }
}
