import SwiftUI

/// The Full screen backdrop: the cover stretched to the whole player, sharp, with the blur layered
/// over it in bands. The blur is softest toward the bottom, where the controls are, and there is a
/// band under the status bar as well. The player draws the sharp cover on top of this.
///
/// The blurred copies come from `BlurredArt.fullscreenBlurs`, rendered once per track, so nothing
/// blurs while the player moves.
struct StretchedArtBackdrop: View {
    /// The cover at full resolution.
    let base: UIImage
    /// Bottom soft, bottom softer, bottom softest, top band: see `BlurredArt.fullscreenBlurs`.
    let blurs: [UIImage]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                picture(base, size: geo.size, blurred: false)
                if blurs.count == 4 {
                    picture(blurs[0], size: geo.size, blurred: true)
                        .mask(fade(0.30, 0.70, rising: true))
                    picture(blurs[1], size: geo.size, blurred: true)
                        .mask(fade(0.50, 0.90, rising: true))
                    picture(blurs[2], size: geo.size, blurred: true)
                        .mask(fade(0.70, 1.00, rising: true))
                    picture(blurs[3], size: geo.size, blurred: true)
                        .mask(fade(0.06, 0.26, rising: false))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }

    /// A blurred copy is enlarged a little, so the soft edge its blur leaves falls outside the player.
    private func picture(_ image: UIImage, size: CGSize, blurred: Bool) -> some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: size.width, height: size.height)
            .clipped()
            .scaleEffect(blurred ? 1.1 : 1)
    }

    /// Clear until `start`, ramping to solid at `end`; reversed when `rising` is false, for the top.
    private func fade(_ start: CGFloat, _ end: CGFloat, rising: Bool) -> some View {
        let near: Color = rising ? .clear : .black
        let far: Color = rising ? .black : .clear
        return LinearGradient(
            stops: [
                .init(color: near, location: 0),
                .init(color: near, location: start),
                .init(color: far, location: end),
                .init(color: far, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
