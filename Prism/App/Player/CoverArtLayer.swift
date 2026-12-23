import SwiftUI

/// The player's artwork as a layer: the sharp cover first, and the blurred copy below it.
///
/// The cover is a square and is never stretched. In the cover backdrop (`growToPill`) it starts at
/// the full width of the screen and grows, as far as the translucent panel below it, and the blur
/// starts where the sharp cover ends. In full screen artwork it stays at the full width.
///
/// `pillTop` is the top edge of the panel, in the player's coordinate space; the layer converts its
/// own origin into that space, so the two line up whatever the safe area is.
struct CoverArtLayer: View {
    let art: UIImage
    /// Four blurred bands, as `BlurredArt.fullscreenBlurs` returns them. Empty means no blur.
    let blurs: [UIImage]
    let pillTop: CGFloat
    let growToPill: Bool
    /// The sharp cover's size as a multiple of the screen width. Full screen only; the backdrop
    /// keeps its own geometry.
    var zoom: CGFloat = 1
    /// Full screen only: where the blur has fully taken over, as a fraction of the height. Nil keeps
    /// the cover backdrop's own fade.
    var fadeEnd: CGFloat? = nil
    /// Full screen only: the moving lights, drawn over the blur and under the sharp cover, so they
    /// show on the blur the artwork leaves uncovered and never on the artwork itself.
    var motion: AnyView? = nil

    /// How far the sharp cover stops short of the panel, so the two never touch.
    private let gapToPill: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let originY = geo.frame(in: .named("player")).minY
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let room = max(0, pillTop - originY - gapToPill)
            let side = growToPill ? max(width, min(room, height)) : width * zoom
            let start = min(1, side / height)
            // Full screen: the sharp cover fades out over its lower part, and the blur begins
            // inside that fade, so the artwork turns into the blur rather than stopping at an edge.
            let bandStart = fadeEnd == nil ? start : start * 0.55

            ZStack(alignment: .top) {
                if blurs.count == 4 {
                    let spans = bandSpans(start: bandStart)
                    band(blurs[0], width: width, height: height)
                        .mask(fade(spans[0].0, spans[0].1))
                    band(blurs[1], width: width, height: height)
                        .mask(fade(spans[1].0, spans[1].1))
                    band(blurs[2], width: width, height: height)
                        .mask(fade(spans[2].0, spans[2].1))
                    band(blurs[3], width: width, height: height)
                        .mask(fade(0.06, 0.26, rising: false))
                }
                if fadeEnd != nil, let motion {
                    // Clear down to the bottom of the sharp cover, lit below it.
                    motion
                        .frame(width: width, height: height, alignment: .top)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .clear, location: min(1, start)),
                                    .init(color: .black, location: min(1, start + 0.04)),
                                    .init(color: .black, location: 1),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
                // The sharp cover is drawn above the blur, so it is never softened.
                Image(uiImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipped()
                    .mask(fadeEnd == nil ? solidMask : sharpFade)
            }
            .frame(width: width, height: height, alignment: .top)
            .clipped()
        }
    }

    /// The cover backdrop's sharp cover is not faded: an all-black mask leaves it as it is.
    private var solidMask: LinearGradient {
        LinearGradient(colors: [.black], startPoint: .top, endPoint: .bottom)
    }

    /// The sharp cover: solid over its top part, clear at its bottom edge, so it dissolves into the
    /// blur below rather than ending on a line. Full screen only.
    private var sharpFade: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: 0.55),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Where the three lower bands start and end. The cover backdrop keeps the original offsets; full
    /// screen spreads them over the distance to `fadeEnd`, so the blur reaches the pill where chosen.
    private func bandSpans(start: CGFloat) -> [(CGFloat, CGFloat)] {
        guard let fadeEnd else {
            return [
                (start, start + 0.25),
                (start + 0.10, start + 0.40),
                (start + 0.20, start + 0.65),
            ]
        }
        let end = max(start + 0.05, fadeEnd)
        let span = end - start
        return [
            (start, start + span * 0.38),
            (start + span * 0.15, start + span * 0.62),
            (start + span * 0.31, end),
        ]
    }

    private func band(_ image: UIImage, width: CGFloat, height: CGFloat) -> some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: width, height: height)
            .clipped()
            .scaleEffect(1.1)
    }

    /// Clear until `start`, solid by `end`; reversed for the top band. Clamped to the frame.
    private func fade(_ start: CGFloat, _ end: CGFloat, rising: Bool = true) -> LinearGradient {
        let a = min(max(0, start), 1)
        let b = min(max(a + 0.001, end), 1)
        let near: Color = rising ? .clear : .black
        let far: Color = rising ? .black : .clear
        return LinearGradient(
            stops: [
                .init(color: near, location: 0),
                .init(color: near, location: a),
                .init(color: far, location: b),
                .init(color: far, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// The panel reports its top edge through this, so the artwork can stop just short of it.
struct PillTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
