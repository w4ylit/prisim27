import SwiftUI

/// The colour of an album page, behind the whole page.
///
/// The top is the wash the header had behind its artwork: the record's blurred sleeve, tinted with
/// the record's colour and faded into the page's black. The same two ramps then run down the full
/// length of the page, so the colour carries on behind the songs and fades into the black at the foot.
/// The artwork and the text are ordinary content above the buttons; nothing is pinned behind them.
struct AlbumWash: View {
    let image: UIImage?
    /// The record's colour, or the page accent when there is none yet.
    let tint: Color
    /// How far the sleeve reaches before its own fade finishes: the height the header had.
    var sleeveHeight: CGFloat = 340

    var body: some View {
        ZStack(alignment: .top) {
            Theme.background

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: sleeveHeight)
                    .clipped()
                    .overlay(sleeveFade)
            }

            // The page-long version of the same fade: the tint peaks in the lower half and the black
            // comes up towards the foot of the page.
            LinearGradient(stops: StickyHeroFade.tintStops(tint), startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: StickyHeroFade.backgroundStops(Theme.background), startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }

    /// The sleeve's own tint and fade, the same ramps the header used over the picture.
    private var sleeveFade: some View {
        ZStack {
            LinearGradient(stops: StickyHeroFade.tintStops(tint), startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: StickyHeroFade.backgroundStops(Theme.background), startPoint: .top, endPoint: .bottom)
        }
    }
}
