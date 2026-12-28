import Foundation

/// Retain for the lifetime of a UI subscription. Extract immutable data before
/// entering the main actor, rather than passing a Notification and its userInfo.
final class MainQueueObservation {
    private let center: NotificationCenter
    private let token: NSObjectProtocol

    init<Value: Sendable>(
        _ name: Notification.Name,
        object: Any? = nil,
        center: NotificationCenter = .default,
        extract: @escaping @Sendable (Notification) -> Value?,
        receive: @escaping @MainActor @Sendable (Value) -> Void
    ) {
        self.center = center
        token = center.addObserver(forName: name, object: object, queue: .main) { notification in
            guard let value = extract(notification) else { return }
            MainActor.assumeIsolated { receive(value) }
        }
    }

    convenience init(
        _ name: Notification.Name,
        object: Any? = nil,
        center: NotificationCenter = .default,
        receive: @escaping @MainActor @Sendable () -> Void
    ) {
        self.init(name, object: object, center: center, extract: { _ in () }) { _ in receive() }
    }

    deinit {
        center.removeObserver(token)
    }
}
