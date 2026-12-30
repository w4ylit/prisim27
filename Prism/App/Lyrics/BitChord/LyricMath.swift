// Copied from BitChordKit ThemingMotion.swift (GPL-3.0): the cubic-bezier solver the panel uses
// for its easing. Kept here so the panel does not depend on BitChord's Theming module.
import Foundation

func lyricCubicBezier(x1: Double, y1: Double, x2: Double, y2: Double, at fraction: Double) -> Double {
    guard fraction > 0, fraction < 1 else { return fraction }
    func sample(_ a1: Double, _ a2: Double, _ t: Double) -> Double {
        // Bernstein form with P0 = 0, P3 = 1.
        let u = 1 - t
        return 3 * u * u * t * a1 + 3 * u * t * t * a2 + t * t * t
    }
    func slope(_ a1: Double, _ a2: Double, _ t: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * a1 + 6 * u * t * (a2 - a1) + 3 * t * t * (1 - a2)
    }
    var t = fraction
    for _ in 0..<8 {
        let error = sample(x1, x2, t) - fraction
        if abs(error) < 1e-7 { return sample(y1, y2, t) }
        let d = slope(x1, x2, t)
        if abs(d) < 1e-6 { break }
        t -= error / d
    }
    var low = 0.0
    var high = 1.0
    t = fraction
    for _ in 0..<60 {
        let x = sample(x1, x2, t)
        if abs(x - fraction) < 1e-9 { break }
        if x < fraction { low = t } else { high = t }
        t = (low + high) / 2
    }
    return sample(y1, y2, t)
}
