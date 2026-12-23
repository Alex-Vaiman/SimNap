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

    /// Names in delivery order. Hidden files are messages still being written.
    public func pendingNames() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: inbox.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }
}
