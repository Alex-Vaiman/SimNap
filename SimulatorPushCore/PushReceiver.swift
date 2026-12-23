#if canImport(UIKit) && targetEnvironment(simulator)
import UIKit

@MainActor
final class PushReceiver {
    static let shared = PushReceiver()

    private let mailbox = PushMailbox(containerURL: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    private var isStarted = false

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
    }

    /// A message that is not taken here stays in the inbox, and the host reports
    /// it as not delivered.
    private func deliverPending() {
        let application = UIApplication.shared
        let selector = #selector(
            UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)
        )
        guard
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
