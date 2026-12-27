import SwiftUI

/// The Solid background: the same colours the moving backdrop uses, laid as one still gradient and
/// softened with a single blur. There are no circles and nothing moves, so it is drawn once per
/// track and not every frame. The gradient runs past the edges so the blur does not fade them.
struct SolidBackdrop: View {
    let colors: [Color]

    var body: some View {
        let set = colors.isEmpty ? LocalPlayer.fallbackPalette : colors
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: set, startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(
                    colors: Array(set.reversed()),
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
                .opacity(0.5)
            }
            .frame(width: geo.size.width * 1.4, height: geo.size.height * 1.4)
            .blur(radius: 48)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .drawingGroup()
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
