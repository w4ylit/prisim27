import SwiftUI
import UIKit

/// A frame counter, for measuring instead of guessing.
///
/// The display link fires once per drawn frame and does nothing but count; the published
/// value is refreshed twice a second, so the badge itself costs one redraw every 500 ms
/// rather than one per frame. A frame counter that drops frames is not a frame counter.
final class FPSMonitor: ObservableObject {
    static let shared = FPSMonitor()

    @Published private(set) var fps: Int = 0

    private var link: CADisplayLink?
    private var frames = 0
    private var lastSample = CACurrentMediaTime()

    private init() {}

    func start() {
        guard link == nil else { return }
        lastSample = CACurrentMediaTime()
        frames = 0
        let l = CADisplayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        link?.invalidate()
        link = nil
        frames = 0
    }

    @objc private func step() {
        frames += 1
        let now = CACurrentMediaTime()
        let span = now - lastSample
        guard span >= 0.5 else { return }
        let measured = Int((Double(frames) / span).rounded())
        frames = 0
        lastSample = now
        if measured != fps { fps = measured }
    }
}

/// The badge. Small, monospaced, top-trailing, out of the way of anything you'd tap.
struct FPSBadge: View {
    @ObservedObject private var monitor = FPSMonitor.shared
    @ObservedObject private var dev = DevOptions.shared

    var body: some View {
        Group {
            if dev.showFPS {
                Text("\(monitor.fps) fps")
                    .font(Theme.mono(10))
                    .foregroundColor(monitor.fps >= 55 ? Theme.accent : (monitor.fps >= 40 ? .yellow : .red))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .panel(radius: 8, fill: Theme.panel)
                    .padding(.top, 6)
                    .padding(.trailing, 8)
            }
        }
        .onAppear { if dev.showFPS { monitor.start() } }
        .onChange(of: dev.showFPS) { on in on ? monitor.start() : monitor.stop() }
    }
}
