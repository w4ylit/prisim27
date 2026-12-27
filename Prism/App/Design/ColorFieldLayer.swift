import SwiftUI
import UIKit

/// The moving colour field, drawn by Core Animation.
///
/// The SwiftUI version (`ColorFieldTimeline`) redraws four gradient circles through the view tree every
/// frame. Here each circle is one `CAGradientLayer` with its position animated by `CAKeyframeAnimation`,
/// so the app does no work per frame: the render server moves the layers. The layout, the speeds and the
/// alphas are the same numbers as the SwiftUI version.
struct ColorFieldLayer: UIViewRepresentable {
    let colors: [Color]
    let motion: Double

    func makeUIView(context: Context) -> ColorFieldHost {
        ColorFieldHost()
    }

    func updateUIView(_ host: ColorFieldHost, context: Context) {
        host.update(colors: colors.map { UIColor($0) }, motion: CGFloat(motion))
    }
}

final class ColorFieldHost: UIView {
    private struct Blob {
        let index: Int
        let size: CGFloat
        let x: CGFloat
        let y: CGFloat
        let travel: CGFloat
        let speed: Double
        let alpha: Float
        let toneIndex: Int
    }

    /// The same four blobs as the SwiftUI version, as fractions of the width and height.
    private static let layout: [Blob] = [
        Blob(index: 0, size: 1.30, x: -0.28, y: -0.20, travel: 0.22, speed: 0.16, alpha: 0.85, toneIndex: 0),
        Blob(index: 1, size: 1.05, x: 0.38, y: 0.05, travel: 0.18, speed: 0.21, alpha: 0.75, toneIndex: 1),
        Blob(index: 2, size: 1.15, x: -0.04, y: 0.36, travel: 0.24, speed: 0.13, alpha: 0.70, toneIndex: 2),
        Blob(index: 3, size: 0.85, x: 0.30, y: -0.36, travel: 0.16, speed: 0.19, alpha: 0.65, toneIndex: 3),
    ]

    private var colors: [UIColor] = []
    private var motion: CGFloat = 1
    /// What the layers were last built for. Rebuilding restarts the motion, so it only happens when
    /// something that shapes the picture changes, not on every SwiftUI update.
    private var builtFor: (CGSize, [UIColor], CGFloat)?
    private var blobLayers: [CAGradientLayer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    func update(colors: [UIColor], motion: CGFloat) {
        self.colors = colors
        self.motion = motion
        rebuildIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        rebuildIfNeeded()
    }

    private func rebuildIfNeeded() {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        if let built = builtFor, built.0 == size, built.2 == motion, built.1 == colors { return }
        builtFor = (size, colors, motion)
        rebuild(size: size)
    }

    private func rebuild(size: CGSize) {
        blobLayers.forEach { $0.removeFromSuperlayer() }
        blobLayers = []

        let set = colors.isEmpty ? [UIColor.systemGray] : colors
        let width = size.width
        let height = size.height
        let centre = CGPoint(x: width / 2, y: height / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for blob in Self.layout {
            let diameter = width * blob.size
            let tone = set[blob.toneIndex % set.count]
            let layer = CAGradientLayer()
            layer.type = .radial
            layer.colors = [tone.cgColor, tone.withAlphaComponent(0).cgColor]
            layer.locations = [0.2, 1.0]
            // The radius runs from the centre to the right edge: half the diameter, as in the SwiftUI version.
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1.0, y: 0.5)
            layer.opacity = blob.alpha
            layer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)

            let cx = centre.x + blob.x * width
            let cy = centre.y + blob.y * height
            let travel = blob.travel * width * motion
            layer.position = CGPoint(x: cx, y: cy)

            // The SwiftUI version moved each blob by cos(t * speed + index * 1.3) on x and by
            // sin(t * speed * 0.8 + index) on y. Sampled over one full period of each, so the loop is seamless.
            let samples = 60
            let period = 2 * Double.pi / blob.speed
            let periodY = 2 * Double.pi / (blob.speed * 0.8)
            let phaseX = Double(blob.index) * 1.3
            let phaseY = Double(blob.index)
            let xs: [CGFloat] = (0...samples).map { k in
                let angle = phaseX + 2 * Double.pi * Double(k) / Double(samples)
                return cx + CGFloat(cos(angle)) * travel
            }
            let ys: [CGFloat] = (0...samples).map { k in
                let angle = phaseY + 2 * Double.pi * Double(k) / Double(samples)
                return cy + CGFloat(sin(angle)) * travel
            }

            let moveX = CAKeyframeAnimation(keyPath: "position.x")
            moveX.values = xs
            moveX.duration = period
            moveX.repeatCount = .infinity
            moveX.calculationMode = .cubic
            moveX.isRemovedOnCompletion = false

            let moveY = CAKeyframeAnimation(keyPath: "position.y")
            moveY.values = ys
            moveY.duration = periodY
            moveY.repeatCount = .infinity
            moveY.calculationMode = .cubic
            moveY.isRemovedOnCompletion = false

            layer.add(moveX, forKey: "moveX")
            layer.add(moveY, forKey: "moveY")
            self.layer.addSublayer(layer)
            blobLayers.append(layer)
        }
        CATransaction.commit()
    }
}
