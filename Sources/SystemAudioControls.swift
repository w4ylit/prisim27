import SwiftUI
import MediaPlayer
import AVKit

/// The real system volume slider (MPVolumeView) — shows the device volume
/// and adjusts it, styled as a slim white bar for the dark player UI.
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let slider = MPVolumeView(frame: .zero)
        slider.backgroundColor = .clear
        slider.showsRouteButton = false
        slider.showsVolumeSlider = true
        // Keep the system slider appearance (it adapts to the dark player
        // on its own) and just tint the thumb white.
        slider.tintColor = .white
        return slider
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// The AirPlay / audio-route picker from the player's bottom bar, wrapped
/// so it can be laid out at a fixed size and centred in its slot.
struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> BoundedVolumeView {
        let view = BoundedVolumeView(frame: .zero)
        view.backgroundColor = .clear
        // Center the ~30pt route button inside whatever space SwiftUI gives us.
        view.routeButton.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        view.routeButton.autoresizingMask = []
        return view
    }

    func updateUIView(_ uiView: BoundedVolumeView, context: Context) {}

    /// Hosts a single AVRoutePickerButton and keeps it centered.
    final class BoundedVolumeView: UIView {
        let routeButton = AVRoutePickerView(frame: .zero)

        override init(frame: CGRect) {
            super.init(frame: frame)
            routeButton.backgroundColor = .clear
            routeButton.prioritizesVideoDevices = false
            addSubview(routeButton)
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Always center the route button within the slot SwiftUI assigns.
            routeButton.frame = CGRect(
                x: (bounds.width - 30) / 2,
                y: (bounds.height - 30) / 2,
                width: 30,
                height: 30
            )
        }
    }
}
