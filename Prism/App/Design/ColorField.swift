import SwiftUI

/// Four slow blobs over the blurred cover, coloured by the record.
///
/// This is the moving version of the backdrop: the cover stays underneath at low
/// opacity and the field gives it somewhere to go, so the screen breathes instead of
/// sitting still. Cheap by construction — four circles, one repeating animation each,
/// blurred once — and it only exists when the backdrop-motion switch is on.
struct ColorField: View {
    let colors: [Color]

    @State private var phase: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let blobs = blobs(for: w, h: h)

            ZStack {
                ForEach(Array(blobs.enumerated()), id: \.offset) { index, blob in
                    Circle()
                        .fill(blob.color)
                        .frame(width: blob.size, height: blob.size)
                        .blur(radius: blob.size * 0.35)
                        .offset(
                            x: blob.x + cos(phase + CGFloat(index)) * blob.travel,
                            y: blob.y + sin(phase + CGFloat(index) * 0.7) * blob.travel
                        )
                        .opacity(0.72)
                }
            }
            .frame(width: w, height: h)
            .compositingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.linear(duration: 48).repeatForever(autoreverses: true)) {
                phase = .pi * 2
            }
        }
    }

    private struct Blob {
        let color: Color
        let size: CGFloat
        let x: CGFloat
        let y: CGFloat
        let travel: CGFloat
    }

    private var travel: CGFloat { CGFloat(DevOptions.shared.motion) }

    private func blobs(for width: CGFloat, h height: CGFloat) -> [Blob] {
        let set = colors.isEmpty ? LocalPlayer.fallbackPalette : colors
        func tone(_ index: Int) -> Color { set[index % set.count] }
        return [
            Blob(color: tone(0), size: width * 1.20, x: -width * 0.30, y: -height * 0.22, travel: width * 0.20 * travel),
            Blob(color: tone(1), size: width * 1.00, x: width * 0.40, y: height * 0.04, travel: width * 0.16 * travel),
            Blob(color: tone(2), size: width * 1.10, x: -width * 0.05, y: height * 0.38, travel: width * 0.22 * travel),
            Blob(color: tone(3), size: width * 0.80, x: width * 0.32, y: -height * 0.38, travel: width * 0.14 * travel),
        ]
    }
}
