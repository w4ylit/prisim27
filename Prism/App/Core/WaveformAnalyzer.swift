import AVFoundation
import Foundation

/// Peak data for the scrubber, computed once per track and cached.
///
/// Crest precomputes a waveform per track into its own database, and that is
/// why its scrubber can show the shape of a song. There is no dependency
/// needed: read the file through `AVAudioFile` in chunks, keep the loudest
/// sample in each of N buckets, normalise. The file is decoded once, off the
/// main thread, and the result is a few hundred floats on disk.
///
/// The drawing is the UI's business — this is the data.
enum WaveformAnalyzer {
    static let bucketCount = 180

    /// Cached peaks for a track, if they have already been computed.
    static func cached(for url: URL, buckets: Int = bucketCount) -> [Float]? {
        guard let data = try? Data(contentsOf: cacheURL(for: url, buckets: buckets)) else { return nil }
        return decode(data)
    }

    /// Computes peaks, writes the cache, and returns them. Returns nil for
    /// anything `AVAudioFile` cannot decode — the UI then draws a plain bar.
    @discardableResult
    static func peaks(for url: URL, buckets: Int = bucketCount) -> [Float]? {
        if let cached = cached(for: url, buckets: buckets) { return cached }

        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(min(file.length, 200_000_000))
        guard frameCount > 0 else { return nil }

        let chunkSize: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else { return nil }

        let channelCount = Int(format.channelCount)
        guard channelCount > 0 else { return nil }

        var peaks = [Float](repeating: 0, count: buckets)
        let framesPerBucket = max(1, Int(frameCount) / buckets)
        var framesRead = 0

        while framesRead < Int(frameCount) {
            do {
                try file.read(into: buffer, frameCount: min(chunkSize, frameCount - AVAudioFrameCount(framesRead)))
            } catch {
                break
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channels = buffer.floatChannelData else { break }

            for frame in 0..<frames {
                var peak: Float = 0
                for channel in 0..<channelCount {
                    peak = max(peak, abs(channels[channel][frame]))
                }
                let bucket = min(buckets - 1, (framesRead + frame) / framesPerBucket)
                if peak > peaks[bucket] { peaks[bucket] = peak }
            }
            framesRead += frames
        }

        guard framesRead > 0 else { return nil }
        // Normalise so a quiet master still fills the scrubber, with a floor so
        // silence is a flat line rather than amplified noise.
        let loudest = peaks.max() ?? 0
        if loudest > 0.0001 {
            peaks = peaks.map { min(1, $0 / loudest) }
        }
        try? encode(peaks).write(to: cacheURL(for: url, buckets: buckets), options: .atomic)
        return peaks
    }

    // MARK: - Cache

    /// A stable key: the path, its size and its modification date. Swift's own
    /// `hashValue` is seeded per launch and would never hit the cache.
    private static func key(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = Int(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(url.path)|\(size)|\(modified)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    private static func cacheURL(for url: URL, buckets: Int) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("Waveforms", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(key(for: url))-\(buckets).wf")
    }

    /// Eight-bit quantised peaks: 180 values in 180 bytes instead of 720, and
    /// 1/255 of a bucket is far below what a 2 pt bar can show.
    private static func encode(_ peaks: [Float]) -> Data {
        Data(peaks.map { UInt8(max(0, min(255, Int(($0 * 255).rounded())))) })
    }

    private static func decode(_ data: Data) -> [Float]? {
        guard !data.isEmpty else { return nil }
        return data.map { Float($0) / 255 }
    }
}
