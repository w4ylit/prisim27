import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Whether surfaces are translucent or solid.
///
/// A static read rather than an environment object, because `panel()` is applied
/// by half the views in the app and an environment lookup inside a `ViewModifier`
/// crashes wherever the object is missing. `AppState` owns the switch and mirrors
/// it here; every view that observes `AppState` redraws when it flips.
enum Glass {
    static var enabled = true
}

/// A liquid surface: the material underneath, a wash of the tint on top, and a
/// hairline that catches the light at the top edge.
struct GlassSurface: View {
    var radius: CGFloat = Theme.corner
    var tint: Color = Theme.panel
    var strength: Double = 0.30
    /// How much of the material is there at all. A tint over a fully present material is
    /// still a slab, which is why the lyrics knob could be taken to zero and look exactly
    /// like it did at 0.16 — the material never moved.
    var materialOpacity: Double = 1

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.ultraThinMaterial)
                .opacity(materialOpacity)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(tint.opacity(strength))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
    }
}

extension Color {
    /// This colour moved `fraction` of the way toward `other`. Used to let a surface take on the cover.
    func mixed(_ other: Color, _ fraction: Double) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 1
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 1
        UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(other).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = CGFloat(max(0, min(1, fraction)))
        return Color(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, opacity: Double(a1))
    }
}

// MARK: - Scrubber

/// One slider, used for both the track position and the volume, because they
/// should behave the same way: hairline at rest, thicker and whiter under the
/// finger, with the numbers either side growing with it.
///
/// That growth is the whole point of the interaction — it says *you are holding
/// this now* without a knob, a tooltip or a modal.
struct LiquidScrubber: View {
    /// 0...1, live value.
    var value: Double
    /// Called continuously while dragging. Must stay cheap: no seeking here.
    var onChange: (Double) -> Void
    /// Called once, when the finger lifts. Seeking belongs here.
    var onCommit: ((Double) -> Void)? = nil
    /// Nil for a slider without end labels (the volume one).
    var leftLabel: String?
    var rightLabel: String?
    /// The fill colour at rest. The cover's accent, when the player passes one.
    var accent: Color = Theme.textPrimary

    @ObservedObject private var dev = DevOptions.shared
    @State private var dragFraction: Double?
    @State private var dragging = false
    /// True for a moment after the finger lifts, while the fill settles on the seek point.
    @State private var settling = false

    private var fraction: Double { min(max(dragFraction ?? value, 0), 1) }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(dragging ? 0.32 : 0.22))
                        .frame(height: dragging ? 11 : 6)
                    Capsule()
                        .fill(dragging ? Color.white : accent)
                        .frame(width: max(0, width * fraction), height: dragging ? 11 : 6)
                }
                .frame(width: width, height: 20, alignment: .leading)
                // The fill follows the value on release too, not only the thickness.
                // Without this the bar snapped to wherever the seek landed — the "ugly"
                // part of letting go — while the growth was already springing nicely.
                // Only while the finger is on the bar, or just after it lifts. During playback the fill
                // follows the clock straight, not with a spring chasing it on every tick.
                .animation(
                    dragging || settling ? .interpolatingSpring(stiffness: 260 * dev.scrubSpeed, damping: 26) : nil,
                    value: fraction
                )
                // A single interpolating spring for thickness and colour: the GIF's
                // growth is one motion, not three that happen to start together.
                .animation(
                    .interpolatingSpring(stiffness: 260 * dev.scrubSpeed, damping: 26),
                    value: dragging
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            if !dragging { dragging = true }
                            let next = min(max(0, Double(gesture.location.x / width)), 1)
                            dragFraction = next
                            onChange(next)
                        }
                        .onEnded { _ in
                            let released = dragFraction ?? value
                            dragging = false
                            dragFraction = nil
                            settling = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { settling = false }
                            onCommit?(released)
                        }
                )
            }
            .frame(height: 20)

            if leftLabel != nil || rightLabel != nil {
                HStack {
                    Text(leftLabel ?? "")
                    Spacer()
                    Text(rightLabel ?? "")
                }
                // Rounded digits, bigger at rest than they were, and bigger again
                // under the finger.
                .font(.system(size: dragging ? 13 : 11, weight: .semibold, design: .rounded))
                .foregroundColor(dragging ? Theme.textPrimary : Theme.textTertiary)
                .animation(
                    .interpolatingSpring(stiffness: 260 * dev.scrubSpeed, damping: 26),
                    value: dragging
                )
            }
        }
    }
}

// MARK: - Volume

/// The system's volume, driven by our own slider.
///
/// iOS offers no setter for output volume; the documented route is to move the
/// slider inside `MPVolumeView`. So one lives in the view tree at 1×1 and almost
/// no opacity, and the visible slider above drives it. That is a hack, but it is
/// the only one that keeps the hardware buttons, the volume HUD and this control
/// showing the same number.
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()

    @Published var level: Double = 0.5
    let routeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    private var observer: NSKeyValueObservation?

    private init() {
        level = Double(AVAudioSession.sharedInstance().outputVolume)
        observer = AVAudioSession.sharedInstance().observe(\.outputVolume) { [weak self] session, _ in
            DispatchQueue.main.async {
                self?.level = Double(session.outputVolume)
            }
        }
    }

    func set(_ value: Double) {
        level = value
        guard let slider = routeView.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = Float(value)
    }
}

/// Keeps `MPVolumeView` alive in the hierarchy so its slider keeps working.
struct SystemVolumeAnchor: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.alpha = 0.02
        host.isUserInteractionEnabled = false
        let volume = SystemVolume.shared.routeView
        // We only want the slider inside it, to drive the hardware volume. Its own
        // route button and track were being drawn anyway — that stray circle and the
        // second airplay glyph the owner kept seeing near the volume pill.
        volume.showsRouteButton = false
        volume.clipsToBounds = true
        volume.alpha = 0.01
        volume.frame = host.bounds
        host.addSubview(volume)
        return host
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
