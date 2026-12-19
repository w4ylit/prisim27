import SwiftUI
import UIKit

/// The pull-down handle, with its gesture owned by UIKit.
///
/// Three builds crashed on dismissal, and every failed fix kept the gesture
/// inside SwiftUI: first a `NavigationView`, then a deferred unmount, then a
/// never-unmounted view that still tracked a SwiftUI `DragGesture`. Crest does
/// not have this problem because its player arrives through a UIKit
/// interactive transition — the gesture and the presentation live in UIKit,
/// where tearing down a SwiftUI body mid-gesture cannot happen.
///
/// This is the smallest version of that idea: one `UIPanGestureRecognizer` on a
/// grabber that is always the same view, reporting translation outward. SwiftUI
/// never sees a gesture, so it can never be mid-gesture when its state changes.
struct PullDownHandle: UIViewRepresentable {
    var onChanged: (CGFloat) -> Void = { _ in }
    var onEnded: (_ translation: CGFloat, _ velocity: CGFloat) -> Void = { _, _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: PullDownHandle

        init(_ parent: PullDownHandle) { self.parent = parent }

        @objc func handle(_ pan: UIPanGestureRecognizer) {
            let translation = pan.translation(in: pan.view)
            switch pan.state {
            case .changed:
                // Downward and more vertical than horizontal, or nothing.
                if translation.y > 0, abs(translation.y) > abs(translation.x) {
                    parent.onChanged(translation.y)
                }
            case .ended, .cancelled, .failed:
                parent.onEnded(translation.y, pan.velocity(in: pan.view).y)
            default:
                break
            }
        }
    }
}
