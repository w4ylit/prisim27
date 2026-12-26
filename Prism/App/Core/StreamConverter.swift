import AVFoundation
import Foundation

/// Plays a file whose format the graph cannot take, by converting it into the
/// graph's format half a second at a time.
///
/// An `AVAudioPlayerNode` schedules in exactly one format, which is why the
/// player used to reconnect — and therefore gap — whenever a 44.1 kHz track was
/// followed by a 96 kHz one. Converting first means the connection never
/// changes: the node gets buffers in the format it already has, back to back,
/// and the run stays unbroken.
///
/// Buffers are produced just ahead of playback rather than all at once: a
/// five-minute song is 115 MB of float PCM if converted in one go.
final class StreamConverter {
    private let file: AVAudioFile
    private let target: AVAudioFormat
    private let converter: AVAudioConverter
    private let node: AVAudioPlayerNode
    private let onFinish: () -> Void
    private let onFailure: (String) -> Void

    /// Half a second at the target rate: long enough that scheduling overhead
    /// does not matter, short enough that a skip does not wait for it.
    private let chunkFrames: AVAudioFrameCount
    private let sourceChunk: AVAudioFrameCount

    private let queue = DispatchQueue(label: "prism.streamconverter", qos: .userInitiated)
    private var scheduledAhead = 0
    private var cancelled = false
    private var finished = false
    private var notifiedFinish = false

    /// Buffers kept in the node's queue. Two covers the moment between one
    /// finishing and the next being produced.
    private let lookahead = 2

    static func make(
        file: AVAudioFile,
        target: AVAudioFormat,
        node: AVAudioPlayerNode,
        startAt time: TimeInterval,
        onFinish: @escaping () -> Void,
        onFailure: @escaping (String) -> Void
    ) -> StreamConverter? {
        guard file.length > 0 else { return nil }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target) else { return nil }
        let startFrame = AVAudioFramePosition(max(0, time) * file.processingFormat.sampleRate)
        file.framePosition = min(max(0, startFrame), file.length)
        return StreamConverter(
            file: file,
            target: target,
            converter: converter,
            node: node,
            onFinish: onFinish,
            onFailure: onFailure
        )
    }

    private init(
        file: AVAudioFile,
        target: AVAudioFormat,
        converter: AVAudioConverter,
        node: AVAudioPlayerNode,
        onFinish: @escaping () -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        self.file = file
        self.target = target
        self.converter = converter
        self.node = node
        self.onFinish = onFinish
        self.onFailure = onFailure
        self.chunkFrames = AVAudioFrameCount(max(1_024, Int(target.sampleRate / 2)))
        self.sourceChunk = AVAudioFrameCount(max(1_024, Int(file.processingFormat.sampleRate / 2)))
    }

    func start() {
        queue.async { self.pump() }
    }

    func cancel() {
        queue.async { self.cancelled = true }
    }

    // MARK: - Producing

    private func pump() {
        guard !cancelled else { return }

        while scheduledAhead < lookahead, !cancelled, !finished {
            guard let buffer = nextBuffer() else { break }
            scheduledAhead += 1
            node.scheduleBuffer(buffer, at: nil, options: []) { [weak self] in
                guard let self else { return }
                self.queue.async {
                    self.scheduledAhead -= 1
                    if self.finished {
                        self.finishIfDrained()
                    } else {
                        self.pump()
                    }
                }
            }
        }
        // The file may have ended while producing the last buffer, with nothing
        // left in flight: that finish would otherwise never be announced.
        finishIfDrained()
    }

    private func finishIfDrained() {
        guard finished, scheduledAhead == 0, !cancelled, !notifiedFinish else { return }
        notifiedFinish = true
        DispatchQueue.main.async { self.onFinish() }
    }

    /// One chunk, converted. Nil means the end of the file or a failure.
    private func nextBuffer() -> AVAudioPCMBuffer? {
        guard !cancelled, !finished else { return nil }
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: chunkFrames) else {
            fail("could not allocate a buffer")
            return nil
        }

        var inputGiven = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if inputGiven {
                // One input per call keeps this incremental; handing back more
                // would read the file to the end to fill a single buffer.
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputGiven = true

            guard let input = AVAudioPCMBuffer(pcmFormat: self.file.processingFormat, frameCapacity: self.sourceChunk) else {
                inputStatus.pointee = .endOfStream
                return nil
            }
            do {
                try self.file.read(into: input)
            } catch {
                // A read error at the tail is an end, not a crash.
                inputStatus.pointee = .endOfStream
                return nil
            }
            if input.frameLength == 0 {
                inputStatus.pointee = .endOfStream
                return nil
            }
            inputStatus.pointee = .haveData
            return input
        }

        switch status {
        case .haveData, .inputRanDry:
            if output.frameLength > 0 { return output }
            finished = true
            return nil
        case .endOfStream:
            finished = true
            return output.frameLength > 0 ? output : nil
        case .error:
            fail(error?.localizedDescription ?? "conversion failed")
            return nil
        @unknown default:
            finished = true
            return nil
        }
    }

    private func fail(_ message: String) {
        guard !cancelled, !notifiedFinish else { return }
        finished = true
        notifiedFinish = true
        DispatchQueue.main.async { self.onFailure(message) }
    }
}
