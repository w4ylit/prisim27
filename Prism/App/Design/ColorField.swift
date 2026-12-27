import SwiftUI

/// A moving colour field, driven by the clock rather than by an implicit animation.
///
/// The previous version relied on `withAnimation` inside `onAppear` to keep six blobs
/// drifting. That animation is fragile: any re-render, any state change, and the
/// repeating animation is replaced or silently dropped — which is exactly the "nothing
/// moves" the owner saw. `TimelineView(.animation)` recomputes the positions from the
/// current time on every frame, so movement cannot be cancelled by a redraw.
/// The moving colour field. Core Animation draws it by default; the SwiftUI version below is kept as
/// the backup, switched on in Dev settings ("Backdrop motion on Core Animation").
struct ColorField: View {
    let colors: [Color]

    @ObservedObject private var dev = DevOptions.shared

    var body: some View {
        if dev.coreAnimationField {
            ColorFieldLayer(colors: colors, motion: dev.motion)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        } else {
            ColorFieldTimeline(colors: colors)
        }
    }
}

/// The SwiftUI version: redraws every blob each frame. Kept as the backup.
struct ColorFieldTimeline: View {
    let colors: [Color]

    @ObservedObject private var dev = DevOptions.shared

    var body: some View {
        // A backdrop does not need the display's refresh rate. Asking for 30 costs
        // half the frames and leaves the other half to the interface, which is where
        // a 5 Hz clock and a transitioning sheet are both competing.
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    ForEach(Array(blobs(for: w, h: h).enumerated()), id: \.offset) { index, blob in
                        Circle()
                            // A radial falloff, not a blur filter. Four full-width
                            // circles blurred at ~150pt every frame is the same cost
                            // that was deliberately removed from the backdrop; a
                            // gradient is the same picture for nothing.
                            .fill(RadialGradient(
                                colors: [blob.color, blob.color.opacity(0)],
                                center: .center,
                                startRadius: blob.size * 0.10,
                                endRadius: blob.size * 0.50
                            ))
                            .frame(width: blob.size, height: blob.size)
                            .offset(
                                x: blob.x + CGFloat(cos(t * blob.speed + Double(index) * 1.3)) * blob.travel,
                                y: blob.y + CGFloat(sin(t * blob.speed * 0.8 + Double(index))) * blob.travel
                            )
                            .opacity(blob.alpha)
                    }
                }
                .frame(width: w, height: h)
            }
            .ignoresSafeArea()
        }
        .allowsHitTesting(false)
    }

    private struct Blob {
        let color: Color
        let size: CGFloat
        let x: CGFloat
        let y: CGFloat
        let travel: CGFloat
        let speed: Double
        let alpha: Double
    }

    private func blobs(for width: CGFloat, h height: CGFloat) -> [Blob] {
        let set = colors.isEmpty ? LocalPlayer.fallbackPalette : colors
        func tone(_ index: Int) -> Color { set[index % set.count] }
        // One revolution every ~40 s at scale 1; the workbench scales the distance,
        // which is the part that reads as motion.
        let travel = CGFloat(dev.motion)
        return [
            Blob(color: tone(0), size: width * 1.30, x: -width * 0.28, y: -height * 0.20,
                 travel: width * 0.22 * travel, speed: 0.16, alpha: 0.85),
            Blob(color: tone(1), size: width * 1.05, x: width * 0.38, y: height * 0.05,
                 travel: width * 0.18 * travel, speed: 0.21, alpha: 0.75),
            Blob(color: tone(2), size: width * 1.15, x: -width * 0.04, y: height * 0.36,
                 travel: width * 0.24 * travel, speed: 0.13, alpha: 0.70),
            Blob(color: tone(3), size: width * 0.85, x: width * 0.30, y: -height * 0.36,
                 travel: width * 0.16 * travel, speed: 0.19, alpha: 0.65),
        ]
    }
}
