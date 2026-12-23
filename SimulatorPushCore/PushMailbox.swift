import Foundation

/// The folders that carry a push from the host to the app, inside the app's
/// own data container.
///
/// The folder a message is in is its state, and a message only moves forward:
/// `inbox` -> `started` -> `completed`. The app moves it to `started` before it
/// calls the delegate, so a message whose delivery was interrupted stays there
/// and is never delivered twice.
public struct PushMailbox: Sendable {
    public static let darwinNotificationName = "com.simnap.simulator-push.message"

    /// How long a message waits for the app. After that the host withdraws it.
    public static let deliveryTimeout: TimeInterval = 5

    public let root: URL

    public init(containerURL: URL) {
        root = containerURL.appendingPathComponent("Library/Caches/com.simnap.simulator-push", isDirectory: true)
    }

    public var inbox: URL { root.appendingPathComponent("inbox", isDirectory: true) }
    public var started: URL { root.appendingPathComponent("started", isDirectory: true) }
    public var completed: URL { root.appendingPathComponent("completed", isDirectory: true) }

    public func createFolders() throws {
        for folder in [inbox, started, completed] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// Takes back the messages of one bridge that the app did not take yet.
    public func removeWaiting(sentBy runID: String) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []
        for name in names where name.contains(runID) {
            try? FileManager.default.removeItem(at: inbox.appendingPathComponent(name))
        }
    }

    /// Names in delivery order. Hidden files are messages still being written.
    /// An old message was left by a bridge that is gone, so it is not delivered.
    public func pendingNames(now: Date = Date()) -> [String] {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: inbox.path)) ?? []
        return names.filter { name in
            let attributes = try? files.attributesOfItem(atPath: inbox.appendingPathComponent(name).path)
            guard !name.hasPrefix("."), let sentAt = attributes?[.modificationDate] as? Date else { return false }
            return now.timeIntervalSince(sentAt) <= Self.deliveryTimeout
        }.sorted()
    }
}
