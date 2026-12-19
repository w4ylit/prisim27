import Foundation

// The donor modules register observation by hand (`registrar.withMutation`),
// because `@Observable` (iOS 17) generates that chatter. Prism's UI observes
// through plain `ObservableObject` bridges, so the registrar only has to exist
// and accept the calls — the mutation itself is the notification.

/// No-op stand-in for the Observation framework's registrar.
struct ObservationRegistrar: Sendable {
    init() {}

    func access<Subject, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {}

    func withMutation<Subject, Member, Result>(
        of subject: Subject,
        keyPath: KeyPath<Subject, Member>,
        _ mutation: () -> Result
    ) -> Result {
        mutation()
    }

    func willSet<Subject, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {}
    func didSet<Subject, Member>(_ subject: Subject, keyPath: KeyPath<Subject, Member>) {}
}

/// `withObservationTracking` (iOS 17) is a one-shot dependency registration.
/// There is no iOS 15 equivalent that can observe an arbitrary closure, so the
/// donor's `follow(_:)` loops would never re-fire. The call runs `apply` once
/// and the onChange closure is dropped.
///
/// Callers that need live updates are re-expressed against Combine in Prism's
/// bridge layer (see PrismBridge.swift); anything still calling this is
/// flagged `SHIM-NOOP` in the donor import report.
func withObservationTracking<T>(_ apply: @escaping () -> T, onChange: @escaping () -> Void) -> T {
    apply()
}
