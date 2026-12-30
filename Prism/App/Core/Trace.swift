import Foundation
import os

/// Breadcrumbs, and a watchdog that notices when the main thread stops.
///
/// Both watchdog reports so far are `0x8badf00d` with no stack traces: the app
/// was killed for not responding, not for crashing. "Not responding" has one
/// cause — the main thread was busy — and no way to tell which work it was
/// doing. This records the last few things the app started, and how long the
/// main thread ever went silent, so the next report names the culprit instead
/// of describing the symptom.
enum Trace {
    private static let lock = NSLock()
    private static var events: [(Date, String)] = []
    private static let limit = 400

    static func mark(_ event: String) {
        lock.lock()
        events.append((Date(), event))
        if events.count > limit { events.removeFirst(events.count - limit) }
        lock.unlock()
    }

    /// Most recent first, for the diagnostics panel.
    static var recent: [String] {
        lock.lock()
        defer { lock.unlock() }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return events.reversed().map { "\(formatter.string(from: $0.0))  \($0.1)" }
    }

    // MARK: - Export

    /// The last `count` breadcrumbs, oldest first, as the text of a log file: the build, when it
    /// was exported, any stall on record, then one line per event.
    static func exportText(count: Int = 120) -> String {
        lock.lock()
        let last = Array(events.suffix(count))
        lock.unlock()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        var lines = [
            "Prism build \(BuildInfo.push)",
            "Exported \(formatter.string(from: Date()))",
            "Last \(last.count) log lines",
            "",
        ]
        if let stall = lastStall {
            lines.append("Main thread stalled \(stall)")
            lines.append("")
        }
        lines += last.map { "\(formatter.string(from: $0.0))  \($0.1)" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes `exportText` to a .txt file in the temporary folder, ready to share.
    static func exportFile(count: Int = 120) throws -> URL {
        let name = "Prism-logs-\(Int(Date().timeIntervalSince1970)).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try exportText(count: count).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Stall watchdog

    private static let queue = DispatchQueue(label: "prism.stall", qos: .utility)
    private static let lastStallKey = "prism.diagnostics.lastStall"
    private static var started = false

    /// Any main-thread silence longer than this is worth reporting. Under a
    /// second is a dropped frame or two; over it, something is blocking.
    private static let threshold: TimeInterval = 1.0

    static func startWatchdog() {
        guard !started else { return }
        started = true
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.25)
        timer.setEventHandler {
            let sent = CFAbsoluteTimeGetCurrent()
            DispatchQueue.main.async {
                let waited = CFAbsoluteTimeGetCurrent() - sent
                if waited > threshold {
                    record(stall: waited)
                }
            }
        }
        timer.resume()
        watchdog = timer
    }

    private static var watchdog: DispatchSourceTimer?

    private static func record(stall: TimeInterval) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let context = recent.prefix(4).joined(separator: " ← ")
        let report = String(
            format: "%.1fs at %@ — before it: %@",
            stall, formatter.string(from: Date()), context
        )
        lock.lock()
        let previous = UserDefaults.standard.string(forKey: lastStallKey)
        lock.unlock()
        // Keep the worst of this session, not the last: a 9s stall is the one
        // worth seeing even if a 1.1s one happened afterwards.
        if let previous, let old = Double(previous.split(separator: "s").first ?? ""), old > stall {
            return
        }
        UserDefaults.standard.set(report, forKey: lastStallKey)
        os_log("PRISM STALL: %{public}@", report)
    }

    static var lastStall: String? {
        UserDefaults.standard.string(forKey: lastStallKey)
    }

    static func clearStall() {
        UserDefaults.standard.removeObject(forKey: lastStallKey)
    }
}
