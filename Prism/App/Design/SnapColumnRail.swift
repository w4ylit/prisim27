import SwiftUI
import UIKit

/// A horizontal rail of columns that moves one column at a time, and shows the leading edge of
/// the next column at its right: about half a row's artwork, as YouTube Music's song rails do,
/// so the reader can see there is more.
///
/// The rail is UIKit underneath because the snap has to hold on iOS 15. A `.page` tab view
/// cannot show the next page, and SwiftUI's paging scroll target is iOS 17. The snap is set in
/// `scrollViewWillEndDragging`, which every iOS version has.
struct SnapColumnRail<Column: View>: UIViewRepresentable {
    /// The width the rail has on the page, measured by the caller (gutter to gutter).
    let width: CGFloat
    let height: CGFloat
    let columnCount: Int
    /// The gap between two columns.
    var spacing: CGFloat = 12
    /// How much of the next column is showing: half a row's artwork.
    let peek: CGFloat
    let column: (Int) -> Column

    private var columnWidth: CGFloat { max(0, width - peek - spacing) }
    /// The distance from one column to the next. The rail snaps to multiples of it.
    private var stride: CGFloat { columnWidth + spacing }
    private var contentWidth: CGFloat {
        guard columnCount > 0 else { return 0 }
        return CGFloat(columnCount) * columnWidth + CGFloat(columnCount - 1) * spacing
    }
    private var maxOffset: CGFloat { max(0, contentWidth - width) }

    private var content: SnapColumnRailContent<Column> {
        SnapColumnRailContent(
            columnCount: columnCount,
            columnWidth: columnWidth,
            spacing: spacing,
            height: height,
            column: column
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.decelerationRate = .fast
        scroll.delegate = context.coordinator

        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        scroll.addSubview(host.view)
        context.coordinator.host = host
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.host?.rootView = content
        context.coordinator.host?.view.frame = CGRect(x: 0, y: 0, width: contentWidth, height: height)
        context.coordinator.stride = stride
        context.coordinator.maxOffset = maxOffset
        scroll.contentSize = CGSize(width: contentWidth, height: height)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var host: UIHostingController<SnapColumnRailContent<Column>>?
        var stride: CGFloat = 0
        var maxOffset: CGFloat = 0

        func scrollViewWillEndDragging(
            _ scrollView: UIScrollView,
            withVelocity velocity: CGPoint,
            targetContentOffset: UnsafeMutablePointer<CGPoint>
        ) {
            guard stride > 0 else { return }
            let raw = targetContentOffset.pointee.x / stride
            // A flick goes on to the next column in its direction; a slow drag goes to the nearest.
            let index: CGFloat
            if velocity.x > 0.2 {
                index = floor(raw) + 1
            } else if velocity.x < -0.2 {
                index = ceil(raw) - 1
            } else {
                index = raw.rounded()
            }
            targetContentOffset.pointee.x = min(max(index * stride, 0), maxOffset)
        }
    }
}

/// The columns themselves, laid out at their fixed width and height.
struct SnapColumnRailContent<Column: View>: View {
    let columnCount: Int
    let columnWidth: CGFloat
    let spacing: CGFloat
    let height: CGFloat
    let column: (Int) -> Column

    var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<columnCount, id: \.self) { index in
                column(index)
                    .frame(width: columnWidth, height: height, alignment: .topLeading)
            }
        }
        .frame(height: height, alignment: .top)
    }
}
