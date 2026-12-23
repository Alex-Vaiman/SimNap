import Foundation
import SimulatorNetworkHostCore
import SimulatorPushCore

public enum PushBridgeError: Error, CustomStringConvertible {
    case alreadyRunning(String)

    public var description: String {
        switch self {
        case .alreadyRunning(let udid):
            return "A push bridge is already running for Simulator \(udid). Two would deliver each push twice."
        }
    }
}

/// Reads the silent pushes that reach one Simulator and hands them to its apps.
/// Its state is used only on `queue`, except what `stopLock` guards.
public final class PushBridge: @unchecked Sendable {
    public struct Event: Encodable, Equatable {
        public enum Kind: String, Encodable {
            /// The Simulator is connected to APNs, and its pushes are seen.
            case ready
            /// A silent push arrived. `body` says whether all of it was read.
            case complete, incomplete, unreadable
            /// The app's delegate was called with the push that has this `id`.
            case delivered
            /// The delegate finished with it.
            case completed
            /// No running app took it.
            case notDelivered
            /// The delegate was called, and did not finish.
            case interrupted
        }

        public let event: Kind
        public var app: String?
        public var id: Int?
        public var type: String?
        public var payload: String?
        public let time: Double
    }

    /// The app can finish a push of an earlier bridge late, and that must never
    /// complete a push of this one. The menu runs many bridges in one process.
    let runID = UUID().uuidString

    private let udid: String
    private let bundleID: String?
    private let parser: PushLogParser
    private let onEvent: (Event) -> Void
    private let queue = DispatchQueue(label: "com.simnap.simulator-push.bridge")
    private let stream = Process()
    private let stopLock = NSLock()
    private var isStopRequested = false
    private var buffer = Data()
    private var isPrepared = false
    private var failure: Error?
    private var hasEnded = false
    private var nextID = 1
    private var seenMessageIDs: Set<String> = []
    private var deliveries: [PushDelivery] = []
    private var timer: DispatchSourceTimer?

    /// Without a `bundleID` the pushes of every app are delivered.
    public init(udid: String, bundleID: String? = nil, typePath: String? = nil, onEvent: @escaping (Event) -> Void) {
        self.udid = udid
        self.bundleID = bundleID
        self.onEvent = onEvent
        parser = PushLogParser(typePath: typePath)
    }

    /// Runs until `stop()`. Returns the exit code of the log stream, so a stream
    /// that ends by itself is not mistaken for a quiet one.
    public func run() throws -> Int32 {
        guard try SimulatorNetworkHostCore().bootedDevices().contains(where: { $0.udid == udid }) else {
            throw HostCoreError.deviceNotBooted(udid)
        }
        let lock = open(try SimNapSupportDirectory.locks().appendingPathComponent("\(udid).push.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { close(lock) }
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw PushBridgeError.alreadyRunning(udid) }

        let output = Pipe()
        stream.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        stream.arguments = [
            "simctl", "spawn", udid, "log", "stream", "--style", "ndjson", "--predicate",
            "process == \"apsd\" AND eventMessage CONTAINS \"Received message for enabled topic\""
        ]
        stream.standardOutput = output
        stream.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.queue.async { self?.receive(data) }
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 0.2)
        timer.setEventHandler { [weak self] in self?.advanceDeliveries() }
        timer.resume()
        self.timer = timer

        defer { timer.cancel() }
        guard try startStream() else { return 0 }
        stream.waitUntilExit()
        timer.cancel()
        queue.sync { withdrawPending() }
        if let failure = queue.sync(execute: { failure }) { throw failure }
        return stream.terminationStatus
    }

    /// Can be called at any moment, also before `run()` has started the stream.
    public func stop() {
        stopLock.withLock {
            isStopRequested = true
            if stream.isRunning { stream.terminate() }
        }
    }

    /// False when the bridge was stopped first. The lock covers the start, so a
    /// stop comes either before it or when there is a stream to end.
    func startStream() throws -> Bool {
        try stopLock.withLock {
            guard !isStopRequested else { return false }
            try stream.run()
            return true
        }
    }

    private var wasStopped: Bool {
        stopLock.withLock { isStopRequested }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line)
        }
    }

    private func handle(_ line: Data) {
        guard !hasEnded else { return }
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            // The stream announces its filter in plain text once it is running.
            if !isPrepared, line.starts(with: Data("Filtering".utf8)) {
                isPrepared = true
                prepare()
            }
            return
        }
        guard
            let message = record["eventMessage"] as? String,
            let (app, push) = parser.parse(message),
            bundleID == nil || app == bundleID
        else { return }
        switch push {
        case .visible:
            return
        case .unreadable:
            emit(.unreadable, app: app)
        case .incomplete(let type):
            emit(.incomplete, app: app, type: type)
        case .complete(let type, let payload, let messageID):
            if let messageID, !seenMessageIDs.insert(messageID).inserted { return }
            deliver(app: app, type: type, payload: payload)
        }
    }

    /// Only after the stream runs, because pushes that waited at Apple arrive as
    /// soon as the push service connects.
    private func prepare() {
        do {
            try LongLogMessages.enable(udid: udid)
            let connection = PushConnection(udid: udid)
            if try !connection.isConnected() { try connection.recover(isCancelled: { self.wasStopped }) }
            if !wasStopped { emit(.ready) }
        } catch {
            failure = error
            stop()
        }
    }

    private func deliver(app: String, type: String?, payload: Data) {
        let id = nextID
        nextID += 1
        emit(.complete, app: app, id: id, type: type, payload: String(data: payload, encoding: .utf8))
        do {
            deliveries.append(
                try PushDelivery(id: id, app: app, type: type, payload: payload, mailbox: mailbox(of: app), runID: runID)
            )
            try Simctl.run(["notify_post", udid, PushMailbox.darwinNotificationName])
        } catch {
            FileHandle.standardError.write(Data("simnap: push \(id) could not be sent: \(error)\n".utf8))
            if deliveries.last?.id != id { emit(.notDelivered, app: app, id: id, type: type) }
        }
    }

    /// Asked for each push, because a reinstall gives the app a new container.
    private func mailbox(of app: String) throws -> PushMailbox {
        let path = try Simctl.run(["get_app_container", udid, app, "data"])
        let mailbox = PushMailbox(containerURL: URL(fileURLWithPath: path, isDirectory: true))
        // Leftovers of an earlier bridge would be delivered as new, or reused.
        if !deliveries.contains(where: { $0.mailbox.root == mailbox.root }) {
            try? FileManager.default.removeItem(at: mailbox.root)
        }
        return mailbox
    }

    /// A stopped bridge delivers nothing more, also not in the seconds that a
    /// message may still wait.
    private func withdrawPending() {
        advanceDeliveries()
        hasEnded = true
        for delivery in deliveries where delivery.withdraw() {
            emit(.notDelivered, app: delivery.app, id: delivery.id, type: delivery.type)
        }
        deliveries = []
    }

    private func advanceDeliveries() {
        deliveries = deliveries.compactMap { delivery in
            var delivery = delivery
            let (outcomes, isFinished) = delivery.advance()
            for outcome in outcomes {
                emit(outcome, app: delivery.app, id: delivery.id, type: delivery.type)
            }
            return isFinished ? nil : delivery
        }
    }

    private func emit(
        _ kind: Event.Kind, app: String? = nil, id: Int? = nil, type: String? = nil, payload: String? = nil
    ) {
        onEvent(Event(event: kind, app: app, id: id, type: type, payload: payload, time: Date().timeIntervalSince1970))
    }
}
