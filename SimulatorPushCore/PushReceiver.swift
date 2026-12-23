#if canImport(UIKit) && targetEnvironment(simulator)
import UIKit

@MainActor
final class PushReceiver {
    static let shared = PushReceiver()

    private let mailbox = PushMailbox(containerURL: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    private var hasLaunched = false
    /// Pushes that the app read by itself and did not deliver yet.
    private var localPushes: [(payload: Data, expiresAt: Date)] = []
    /// A push can come both ways when a bridge is turned on or off.
    private var deliveredMessageIDs: Set<String> = []

    func start(wait: TimeInterval) {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async { PushReceiver.shared.deliverPending() }
            },
            PushMailbox.darwinNotificationName as CFString,
            nil,
            .deliverImmediately
        )
        // A push can already wait here: one that came before this observer, or
        // while the app was in the background.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { PushReceiver.shared.becameActive() }
        }
        if UIApplication.shared.applicationState == .active { becameActive() }
        LocalPushStream()?.start { payload, arrivedAt in
            DispatchQueue.main.async { PushReceiver.shared.receive(payload, expiresAt: arrivedAt.addingTimeInterval(wait)) }
        }
    }

    private func receive(_ payload: Data, expiresAt: Date) {
        localPushes.removeAll { $0.expiresAt < Date() }
        localPushes.append((payload, expiresAt))
        deliverPending()
    }

    private func becameActive() {
        hasLaunched = true
        deliverPending()
    }

    /// A message that is not taken here stays in the inbox, and the host reports
    /// it as not delivered.
    private func deliverPending() {
        let application = UIApplication.shared
        let selector = #selector(
            UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)
        )
        // Before the first activation the app may still be setting itself up.
        guard
            hasLaunched,
            application.applicationState != .background,
            let delegate = application.delegate,
            delegate.responds(to: selector)
        else { return }

        for name in mailbox.pendingNames() {
            let started = mailbox.started.appendingPathComponent(name)
            let completed = mailbox.completed.appendingPathComponent(name)
            do {
                try FileManager.default.moveItem(at: mailbox.inbox.appendingPathComponent(name), to: started)
            } catch {
                continue // The host withdrew it.
            }
            guard let data = try? Data(contentsOf: started) else { continue }
            deliver(data, to: delegate) {
                try? FileManager.default.moveItem(at: started, to: completed)
            }
        }

        let pushes = localPushes.filter { $0.expiresAt >= Date() }
        localPushes = []
        for push in pushes { deliver(push.payload, to: delegate) {} }
    }

    private func deliver(_ data: Data, to delegate: UIApplicationDelegate, completion: @escaping () -> Void) {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any] else { return }
        if let id = payload["gcm.message_id"] as? String, !deliveredMessageIDs.insert(id).inserted {
            return completion()
        }
        delegate.application?(UIApplication.shared, didReceiveRemoteNotification: payload) { _ in completion() }
    }
}
#endif
