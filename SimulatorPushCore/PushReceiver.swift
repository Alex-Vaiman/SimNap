#if canImport(UIKit) && targetEnvironment(simulator)
import UIKit

@MainActor
final class PushReceiver {
    static let shared = PushReceiver()

    private let mailbox = PushMailbox(containerURL: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    private var isStarted = false
    private var hasLaunched = false

    func start() {
        guard !isStarted else { return }
        isStarted = true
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
            guard
                let data = try? Data(contentsOf: started),
                let payload = try? JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any]
            else { continue }

            delegate.application?(application, didReceiveRemoteNotification: payload) { _ in
                try? FileManager.default.moveItem(at: started, to: completed)
            }
        }
    }
}
#endif
