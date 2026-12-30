import SwiftUI

/// A vertical stack for a long list of rows.
///
/// Dev settings → Lazy lists decides how it lays out. Off, every row is laid out at once, as before. On,
/// only the rows near the screen are laid out, which is the cheaper choice for a long list. A short list
/// gains nothing from it.
struct ListStack<Content: View>: View {
    var alignment: HorizontalAlignment = .center
    var spacing: CGFloat? = nil
    @ViewBuilder var content: () -> Content

    @ObservedObject private var layout = ListLayout.shared

    var body: some View {
        if layout.virtualized {
            LazyVStack(alignment: alignment, spacing: spacing, content: content)
        } else {
            VStack(alignment: alignment, spacing: spacing, content: content)
        }
    }
}
