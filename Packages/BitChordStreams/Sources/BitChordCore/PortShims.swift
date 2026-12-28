// Small stand-ins for the BitChord helpers that `TrackLog` and the resolver use.
// The iOS port keeps no log file and no os.Logger category table; these keep the same signatures.
import Foundation

/// Stands in for BitChord's `DebugLog.describe`: a message with its error appended.
enum DebugLog {
    static func describe(_ message: String, _ error: Error?) -> String {
        guard let error else { return message }
        return "\(message): \(error.localizedDescription)"
    }
}

/// Truncates a log line to `limit` characters, with an ellipsis when it was cut.
enum PortLogText {
    static func cap(_ message: String, to limit: Int) -> String {
        guard message.count > limit, limit > 1 else { return message }
        return String(message.prefix(limit - 1)) + "…"
    }
}
