import SwiftUI

/// Apple Music-style hairline slider — the scrubber and volume control
/// look from iOS 27: a 4pt rounded track (white 20%) with a white fill
/// and a small 10pt thumb. While dragging, the track swells to 6pt and
/// the thumb to 13pt, exactly like the real player.
///
/// Programmatic value changes ease over 200ms (the smooth progress-bar
/// behavior studied from Simple-Lyrics); drags track the finger with no
/// lag. The whole strip is the touch target.
struct HairlineSlider: View {
    /// Normalized value, 0...1.
    @Binding var value: Double
    /// `true` while the user is dragging (start/end of a scrub or volume change).
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var isDragging = false

    private var fraction: CGFloat { CGFloat(min(max(value, 0), 1)) }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let trackHeight: CGFloat = isDragging ? 6 : 4
            let thumbDiameter: CGFloat = isDragging ? 13 : 10
            // Thumb center travels inset by its radius so it never overhangs.
            let travel = w - thumbDiameter
            let thumbX = thumbDiameter / 2 + fraction * travel

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.2))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(Color.white)
                    .frame(
                        width: max(fraction * travel + thumbDiameter, thumbDiameter),
                        height: trackHeight
                    )

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: thumbX - thumbDiameter / 2)
            }
            .frame(width: w, height: max(trackHeight, thumbDiameter))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(drag(width: w, travel: travel, thumbDiameter: thumbDiameter))
            // Ease programmatic jumps (200ms), but track the finger with
            // zero lag while dragging.
            .animation(isDragging ? nil : .easeOut(duration: 0.2), value: value)
            .animation(.easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 26)
    }

    private func drag(width: CGFloat, travel: CGFloat, thumbDiameter: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                if !isDragging {
                    isDragging = true
                    onEditingChanged(true)
                }
                let raw = (gesture.location.x - thumbDiameter / 2) / max(travel, 1)
                value = Double(min(max(raw, 0), 1))
            }
            .onEnded { _ in
                isDragging = false
                onEditingChanged(false)
            }
    }
}
