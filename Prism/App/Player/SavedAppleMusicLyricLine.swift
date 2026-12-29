import SwiftUI

/// The one-line lyric display from the Apple Music player, saved as it was so it can be reused in a
/// custom view. It shows one line, fades it in and out when the line changes, and draws nothing when
/// there is no line to show. Give it the line index, the lines, and a colour; it has no other
/// dependencies besides the theme.
///
/// The Apple Music player still uses its own copy (`AppleMusicPlayerView.lyricLine`) for now.
struct SavedAppleMusicLyricLine: View {
    /// The index of the line to show, or nil for none.
    let index: Int?
    /// The lyric lines; `index` picks one of them.
    let lines: [LyricLine]
    /// Text colour. The Apple Music player passes its ink's primary colour.
    let color: Color

    var body: some View {
        ZStack {
            if let index, lines.indices.contains(index) {
                Text(lines[index].text)
                    .font(Theme.body(16))
                    .foregroundColor(color)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
                    .id(index)
                    .transition(.opacity)
            }
        }
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .animation(Motion.quick, value: index)
    }
}
