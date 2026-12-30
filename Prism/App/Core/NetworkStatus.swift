import Foundation
import Network

/// Whether there is a network at all.
///
/// The app has two shapes: a full music client online, and an offline player for
/// what is already on the device. Deciding which shape to be is the shell's job,
/// but the fact itself is here — one monitor, one published answer.
@MainActor
final class NetworkStatus: ObservableObject {
    static let shared = NetworkStatus()

    /// Optimistic until told otherwise: a first launch on a working network must
    /// not flash the offline layout while the monitor warms up.
    @Published private(set) var isOnline = true

    private let monitor = NWPathMonitor()
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.isOnline != online else { return }
                self.isOnline = online
                Trace.mark(online ? "network up" : "network down")
            }
        }
        monitor.start(queue: DispatchQueue(label: "prism.network", qos: .utility))
    }
}
