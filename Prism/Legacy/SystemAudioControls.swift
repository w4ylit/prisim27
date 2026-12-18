import SwiftUI
import MediaPlayer
import AVKit

/// System volume model: reads via AVAudioSession KVO and writes through an
/// attached MPVolumeView's slider (the only public path to the system
/// volume). The visible control is the shared HairlineSlider.
final class SystemVolumeModel: ObservableObject {
    @Published var value: Double

    /// Stays in the hierarchy off-layout; hidden and non-interactive.
    let bridge = MPVolumeView(frame: CGRect(x: -10000, y: -10000, width: 1, height: 1))
    private var observation: NSKeyValueObservation?

    init() {
        value = Double(AVAudioSession.sharedInstance().outputVolume)
        bridge.isUserInteractionEnabled = false
        bridge.backgroundColor = .clear
        bridge.alpha = 0.001
        observation = AVAudioSession.sharedInstance().observe(
            \.outputVolume,
            options: [.initial, .new]
        ) { [weak self] _, _ in
            let v = Double(AVAudioSession.sharedInstance().outputVolume)
            DispatchQueue.main.async {
                guard let self = self else { return }
                // Ignore echo right after our own write — same value anyway.
                if abs(self.value - v) > 0.001 {
                    self.value = v
                }
            }
        }
    }

    func set(_ v: Double) {
        value = v
        if let slider = bridge.subviews.compactMap({ $0 as? UISlider }).first {
            slider.setValue(Float(v), animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }
}

/// Apple-style hairline volume slider bound to the real system volume —
/// speaker icons on both sides are composed by the player.
struct SystemVolumeSlider: View {
    @StateObject private var model = SystemVolumeModel()

    var body: some View {
        HairlineSlider(
            value: Binding(
                get: { model.value },
                set: { model.set($0) }
            )
        )
        .overlay(
            // Keeps the MPVolumeView attached to a window (required for
            // writes) without participating in layout or hit testing.
            VolumeBridgeView(model: model)
                .frame(width: 1, height: 1)
                .opacity(0.001)
        )
        .accessibilityLabel("Volume")
        .accessibilityValue("\(Int(model.value * 100)) percent")
    }
}

private struct VolumeBridgeView: UIViewRepresentable {
    @ObservedObject var model: SystemVolumeModel

    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: .zero)
        host.isUserInteractionEnabled = false
        host.backgroundColor = .clear
        host.clipsToBounds = false
        host.addSubview(model.bridge)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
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
