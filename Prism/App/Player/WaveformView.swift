import SwiftUI

/// The scrubber's shape. Crest precomputes a waveform per track and draws it
/// under the hairline, which is most of why its scrubber reads as "alive" rather
/// than "a thin line". The peaks come from `player.waveform`; this only draws.
///
/// `Canvas` rather than 180 views: one draw call per frame, and the SE has no
/// headroom for a hundred and eighty capsules re-laying out five times a second.
struct WaveformView: View {
    let peaks: [Float]
    let progress: Double
    var played: Color = Theme.textPrimary
    var unplayed: Color = Color.white.opacity(0.26)

    var body: some View {
        Canvas { context, size in
            guard !peaks.isEmpty, size.width > 0 else { return }
            let count = peaks.count
            let step = size.width / CGFloat(count)
            let barWidth = max(1, step * 0.62)
            let cut = Int((progress * Double(count)).rounded())

            for (index, peak) in peaks.enumerated() {
                let height = max(2, CGFloat(peak) * size.height)
                let rect = CGRect(
                    x: CGFloat(index) * step + (step - barWidth) / 2,
                    y: (size.height - height) / 2,
                    width: barWidth,
                    height: height
                )
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                context.fill(path, with: .color(index < cut ? played : unplayed))
            }
        }
        .allowsHitTesting(false)
    }
}
