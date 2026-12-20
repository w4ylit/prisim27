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
                        .opacity(0.55)
                }
            }
            .frame(width: w, height: h)
            .compositingGroup()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.linear(duration: 26).repeatForever(autoreverses: true)) {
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

    private func blobs(for width: CGFloat, h height: CGFloat) -> [Blob] {
        let set = colors.isEmpty ? LocalPlayer.fallbackPalette : colors
        func tone(_ index: Int) -> Color { set[index % set.count] }
        return [
            Blob(color: tone(0), size: width * 1.15, x: -width * 0.25, y: -height * 0.18, travel: width * 0.10),
            Blob(color: tone(1), size: width * 0.95, x: width * 0.35, y: height * 0.02, travel: width * 0.08),
            Blob(color: tone(2), size: width * 1.05, x: -width * 0.05, y: height * 0.34, travel: width * 0.12),
            Blob(color: tone(3), size: width * 0.75, x: width * 0.28, y: -height * 0.34, travel: width * 0.06),
        ]
    }
}
