import Foundation

/// Owns block-based NotificationCenter registrations and removes them when their owner ends.
public final class NotificationObservers: @unchecked Sendable { // unchecked Sendable: the lock protects registrations; removal is safe on any thread
    private let lock = NSLock()
    private var registrations: [(NotificationCenter, NSObjectProtocol)] = []

    /// Starts with no registration.
    public init() {}

    /// Registers `handler` for the notification; it runs on the main queue until `removeAll` or the end of this object.
    public func observe(_ name: Notification.Name, object: Any? = nil, center: NotificationCenter = .default,
                        handler: @escaping @Sendable (Notification) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main, using: handler)
        lock.lock()
        registrations.append((center, token))
        lock.unlock()
    }

    /// Removes every registration made so far.
    public func removeAll() {
        lock.lock()
        let old = registrations
        registrations.removeAll()
        lock.unlock()
        for (center, token) in old { center.removeObserver(token) }
    }

    deinit { removeAll() }
}
