import AVFoundation
import MediaToolbox

// Spatial audio for streamed songs: a stereo widener run in an audio tap on the player item.
//
// Ported from BitChord-iOS's `SpatialAudioProcessor` (GPL-3.0). It is the same widening: a mid/side
// width boost, a short low-passed cross-feed from the other ear, and make-up gain. Only the widening is
// here, not BitChord's whole DSP chain. Stereo Float32 audio is widened; anything else passes through.
//
// Local files play through the engine, which has no tap point, so they are not widened.

enum SpatialAudio {
    /// The Settings switch (Playback). Read when a streamed song loads, so a change applies from the next song.
    static let key = "prism.spatialAudio.v1"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Puts the widener on a streamed item. The audio tracks load first; if that or the tap fails, the
    /// song plays unchanged.
    static func attach(to item: AVPlayerItem) {
        let asset = item.asset
        Task { @MainActor in
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
                  let track = tracks.first,
                  let tap = makeTap() else { return }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
        }
    }

    private static func makeTap() -> MTAudioProcessingTap? {
        let widener = Widener()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(widener).toOpaque(),
            init: widenerInit,
            finalize: widenerFinalize,
            prepare: widenerPrepare,
            unprepare: widenerUnprepare,
            process: widenerProcess
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tap
        )
        guard status == noErr, let tap else {
            Unmanaged<Widener>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        return tap
    }
}

/// The widening state. Only the audio thread touches it, between prepare and unprepare.
private final class Widener {
    private static let widthGain: Float = 2.5
    private static let outputGain: Float = 0.82
    private static let crossfeedGain: Float = 0.2
    private static let lowpassCoefficient: Float = 0.3
    private static let delayMilliseconds = 15

    private var active = false
    private var size = 0
    private var delayLeft: UnsafeMutablePointer<Float>?
    private var delayRight: UnsafeMutablePointer<Float>?
    private var index = 0
    private var lowLeft: Float = 0
    private var lowRight: Float = 0

    deinit { releaseDelay() }

    func prepare(sampleRate: Double, channels: Int, isFloat32: Bool) {
        releaseDelay()
        guard isFloat32, channels == 2, sampleRate > 0 else {
            active = false
            return
        }
        size = max(Int((sampleRate * Double(Self.delayMilliseconds) / 1000).rounded()), 1)
        let left = UnsafeMutablePointer<Float>.allocate(capacity: size)
        let right = UnsafeMutablePointer<Float>.allocate(capacity: size)
        left.initialize(repeating: 0, count: size)
        right.initialize(repeating: 0, count: size)
        delayLeft = left
        delayRight = right
        index = 0
        lowLeft = 0
        lowRight = 0
        active = true
    }

    func reset() {
        releaseDelay()
        active = false
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard active, frames > 0 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        if buffers.count >= 2, let l = buffers[0].mData, let r = buffers[1].mData {
            widen(left: l.assumingMemoryBound(to: Float.self),
                  right: r.assumingMemoryBound(to: Float.self),
                  stride: 1, frames: frames)
        } else if buffers.count == 1, buffers[0].mNumberChannels == 2, let data = buffers[0].mData {
            let samples = data.assumingMemoryBound(to: Float.self)
            widen(left: samples, right: samples + 1, stride: 2, frames: frames)
        }
    }

    private func widen(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                       stride: Int, frames: Int) {
        guard let delayLeft, let delayRight else { return }
        var i = index
        var lowL = lowLeft
        var lowR = lowRight
        for frame in 0..<frames {
            let at = frame * stride
            let inL = left[at]
            let inR = right[at]
            let mid = (inL + inR) * 0.5
            let side = (inL - inR) * 0.5 * Self.widthGain
            var wideL = mid + side
            var wideR = mid - side
            lowL += Self.lowpassCoefficient * (delayRight[i] - lowL)
            lowR += Self.lowpassCoefficient * (delayLeft[i] - lowR)
            wideL += lowL * Self.crossfeedGain
            wideR += lowR * Self.crossfeedGain
            delayLeft[i] = inL
            delayRight[i] = inR
            i = (i + 1) % size
            left[at] = wideL * Self.outputGain
            right[at] = wideR * Self.outputGain
        }
        index = i
        lowLeft = lowL
        lowRight = lowR
    }

    private func releaseDelay() {
        delayLeft?.deallocate()
        delayRight?.deallocate()
        delayLeft = nil
        delayRight = nil
        size = 0
    }
}

private func widener(_ tap: MTAudioProcessingTap) -> Unmanaged<Widener> {
    Unmanaged<Widener>.fromOpaque(MTAudioProcessingTapGetStorage(tap))
}

private let widenerInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storageOut in
    storageOut.pointee = clientInfo
}

private let widenerFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    widener(tap).release()
}

private let widenerPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    let description = format.pointee
    let isFloat32 = description.mFormatID == kAudioFormatLinearPCM
        && (description.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        && description.mBitsPerChannel == 32
    widener(tap).takeUnretainedValue().prepare(
        sampleRate: description.mSampleRate,
        channels: Int(description.mChannelsPerFrame),
        isFloat32: isFloat32
    )
}

private let widenerUnprepare: MTAudioProcessingTapUnprepareCallback = { tap in
    widener(tap).takeUnretainedValue().reset()
}

private let widenerProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, bufferList, framesOut, flagsOut in
    var range = CMTimeRange()
    let status = MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, &range, framesOut)
    guard status == noErr else {
        framesOut.pointee = 0
        return
    }
    widener(tap).takeUnretainedValue().process(bufferList, frames: Int(framesOut.pointee))
}
