import Foundation
import SimulatorPushCore

/// Follows one message through the app's mailbox. A message is never sent twice.
struct PushDelivery {
    /// iOS gives an app 30 seconds to finish a background push.
    static let completionTimeout: TimeInterval = 30

    let id: Int
    let app: String
    let type: String?
    let mailbox: PushMailbox
    let expiresAt: Date
    /// When the app took the message.
    private var deliveredAt: Date?
    var wasDelivered: Bool { deliveredAt != nil }

    let name: String

    init(id: Int, app: String, type: String?, payload: Data, mailbox: PushMailbox, runID: String, expiresAt: Date) throws {
        self.id = id
        name = "\(runID)-\(String(format: "%06d", id)).json"
        self.app = app
        self.type = type
        self.mailbox = mailbox
        self.expiresAt = expiresAt
        try mailbox.send(payload, name: name, expiresAt: expiresAt)
    }

    /// What is new since the last call, and whether anything can still change.
    mutating func advance(now: Date = Date()) -> (outcomes: [PushBridge.Event.Kind], isFinished: Bool) {
        let files = FileManager.default
        var outcomes: [PushBridge.Event.Kind] = []
        // In this order, a message that moves between the two checks is still seen.
        let isStarted = files.fileExists(atPath: mailbox.started.appendingPathComponent(name).path)
        let isCompleted = files.fileExists(atPath: mailbox.completed.appendingPathComponent(name).path)

        if (isStarted || isCompleted) && !wasDelivered {
            deliveredAt = now
            outcomes.append(.delivered)
        }
        if isCompleted { return (outcomes + [.completed], true) }

        if let deliveredAt = deliveredAt {
            let isOverdue = now.timeIntervalSince(deliveredAt) > Self.completionTimeout
            return isOverdue ? (outcomes + [.interrupted], true) : (outcomes, false)
        }
        let overdue = now.timeIntervalSince(expiresAt)
        guard overdue > 0 else { return (outcomes, false) }
        do {
            // Fails when the app took the message at this very moment.
            try files.removeItem(at: mailbox.inbox.appendingPathComponent(name))
        } catch where files.fileExists(atPath: mailbox.root.path) && overdue <= Self.completionTimeout {
            return (outcomes, false)
        } catch {
            // The app was removed or reinstalled with its data.
        }
        return (outcomes + [.notDelivered], true)
    }
}
