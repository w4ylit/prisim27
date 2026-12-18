import Foundation

/// Pure formatting helpers — no UI, no AVFoundation, so they are unit-testable
/// in the host-less test bundle.
enum Fmt {
    /// 3:07 · 1:02:44
    static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    /// 50 m · 3 h 12 m — the Home "listening time" readout.
    static func listening(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 60 { return "\(minutes) m" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) m"
    }

    /// 2,304 kbps
    static func bitrate(_ kbps: Int) -> String {
        guard kbps > 0 else { return "— kbps" }
        let digits = String(kbps)
        var grouped = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { grouped.append(",") }
            grouped.append(ch)
        }
        return "\(grouped) kbps"
    }

    /// 24/96 — bit depth over sample rate in kHz (16/44.1 when there is no depth).
    static func resolution(bits: Int, sampleRate: Double) -> String {
        guard sampleRate > 0 else { return "—" }
        let khz = sampleRate / 1000
        let rateText = khz == khz.rounded()
            ? String(format: "%.0f", khz)
            : String(format: "%.1f", khz)
        return bits > 0 ? "\(bits)/\(rateText)" : rateText
    }

    /// The dock's technical line: "FLAC 24/96 · 2,304 kbps".
    static func techLine(format: String, bits: Int, sampleRate: Double, bitrateKbps: Int) -> String {
        var parts: [String] = []
        if !format.isEmpty { parts.append(format) }
        if sampleRate > 0 { parts.append(resolution(bits: bits, sampleRate: sampleRate)) }
        if bitrateKbps > 0 { parts.append(bitrate(bitrateKbps)) }
        return parts.joined(separator: " · ")
    }

    /// "47 songs" / "1 song"
    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }

    /// 12.4 MB · 840 KB · 1.2 GB
    static func bytes(_ count: Int64) -> String {
        guard count > 0 else { return "0 KB" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(count)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        let decimals: Int = (unit == 0 || value >= 100) ? 0 : 1
        return String(format: "%.\(decimals)f %@", value, units[unit])
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", max(0, min(1, value)) * 100)
    }
}
