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
    let sentAt: Date
    /// Whether the app took the message.
    private(set) var wasDelivered = false

    let name: String

    init(id: Int, app: String, type: String?, payload: Data, mailbox: PushMailbox, runID: String, now: Date = Date()) throws {
        self.id = id
        name = "\(runID)-\(String(format: "%06d", id)).json"
        self.app = app
        self.type = type
        self.mailbox = mailbox
        sentAt = now
        try mailbox.createFolders()
        // Written under a hidden name first, so the app never reads half a file.
        let hidden = mailbox.inbox.appendingPathComponent(".\(name)")
        try payload.write(to: hidden)
        try FileManager.default.moveItem(at: hidden, to: mailbox.inbox.appendingPathComponent(name))
    }

    /// What is new since the last call, and whether anything can still change.
    mutating func advance(now: Date = Date()) -> (outcomes: [PushBridge.Event.Kind], isFinished: Bool) {
        let files = FileManager.default
        var outcomes: [PushBridge.Event.Kind] = []
        // In this order, a message that moves between the two checks is still seen.
        let isStarted = files.fileExists(atPath: mailbox.started.appendingPathComponent(name).path)
        let isCompleted = files.fileExists(atPath: mailbox.completed.appendingPathComponent(name).path)

        if (isStarted || isCompleted) && !wasDelivered {
            wasDelivered = true
            outcomes.append(.delivered)
        }
        if isCompleted { return (outcomes + [.completed], true) }

        let age = now.timeIntervalSince(sentAt)
        if wasDelivered {
            return age > Self.completionTimeout ? (outcomes + [.interrupted], true) : (outcomes, false)
        }
        guard age > PushMailbox.deliveryTimeout else { return (outcomes, false) }
        do {
            // Fails when the app took the message at this very moment.
            try files.removeItem(at: mailbox.inbox.appendingPathComponent(name))
        } catch where files.fileExists(atPath: mailbox.root.path) && age <= Self.completionTimeout {
            return (outcomes, false)
        } catch {
            // The app was removed or reinstalled with its data.
        }
        return (outcomes + [.notDelivered], true)
    }
}
