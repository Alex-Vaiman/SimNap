import Foundation
import notify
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
            /// The delegate was called, and did not finish in time or before the
            /// bridge ended.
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

    private static let lockTimeout: TimeInterval = 5
    private static let finishTimeout: TimeInterval = 2

    private let udid: String
    private let bundleID: String?
    private let givesWay: Bool
    private let parser: PushLogParser
    private let onEvent: (Event) -> Void
    let queue = DispatchQueue(label: "com.simnap.simulator-push.bridge")
    private let stream = Process()
    private let stopLock = NSLock()
    private var isStopRequested = false
    /// Every mailbox that this bridge wrote to.
    private let wait: TimeInterval
    private var usedMailboxes: [URL: PushMailbox] = [:]
    private var lock: Int32 = -1
    private var buffer = Data()
    private var isPrepared = false
    private var failure: Error?
    private var nextID = 1
    private var seenMessageIDs: Set<String> = []
    private var deliveries: [PushDelivery] = []
    private var timer: DispatchSourceTimer?

    /// Without a `bundleID` the pushes of every app are delivered. `wait` is how
    /// long a push waits for its app to come to the foreground. A bridge that
    /// `givesWay` ends when another one wants the same Simulator, and leaves its
    /// waiting pushes for the app.
    public init(
        udid: String, bundleID: String? = nil, typePath: String? = nil,
        wait: TimeInterval = SimulatorPush.defaultWait, givesWay: Bool = false,
        onEvent: @escaping (Event) -> Void
    ) {
        self.udid = udid
        self.bundleID = bundleID
        self.wait = max(wait, SimulatorPush.minimumWait)
        self.givesWay = givesWay
        self.onEvent = onEvent
        parser = PushLogParser(typePath: typePath)
    }

    /// Whether a bridge runs for this Simulator, in this process or in another.
    public static func isRunning(udid: String) throws -> Bool {
        PushBridgeLock.isHeld(file: PushBridgeLock.file(udid: udid, in: try SimNapSupportDirectory.locks()))
    }

    private var requestName: String { "com.simnap.push-bridge.request.\(udid)" }

    /// Runs until `stop()`. Returns the exit code of the log stream, so a stream
    /// that ends by itself is not mistaken for a quiet one.
    public func run() throws -> Int32 {
        guard try SimulatorNetworkHostCore().bootedDevices().contains(where: { $0.udid == udid }) else {
            throw HostCoreError.deviceNotBooted(udid)
        }
        lock = open(PushBridgeLock.file(udid: udid, in: try SimNapSupportDirectory.locks()).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { close(lock) }
        // A bridge that was just turned off, or that gives way, needs a moment to end.
        let deadline = Date().addingTimeInterval(Self.lockTimeout)
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard lock >= 0, Date() < deadline else { throw PushBridgeError.alreadyRunning(udid) }
            guard !wasStopped else { return 0 }
            if !givesWay { notify_post(requestName) }
            Thread.sleep(forTimeInterval: 0.1)
        }
        PushBridgeLock.clear(lock: lock)
        var request = NOTIFY_TOKEN_INVALID
        if givesWay {
            notify_register_dispatch(requestName, &request, .global()) { [weak self] _ in self?.stop() }
        }
        defer { notify_cancel(request) }

        let output = Pipe()
        stream.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        stream.arguments = ["simctl", "spawn", udid] + PushLogParser.logArguments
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
        end()
        if let failure = queue.sync(execute: { failure }) { throw failure }
        return stream.terminationStatus
    }

    /// The stop comes first: when the stream ended by itself, it also ends a wait
    /// for APNs on the queue, and a bridge without a stream is never ready.
    func end() {
        stop()
        queue.sync { finishDeliveries() }
    }

    /// Can be called at any moment and more than once, also before `run()` has started the stream.
    /// When it returns, no app can take a push of this bridge any more, except of one that `givesWay`.
    public func stop() {
        stopLock.withLock {
            isStopRequested = true
            if !givesWay {
                for mailbox in usedMailboxes.values { mailbox.removeWaiting(sentBy: runID) }
            }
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

    var wasStopped: Bool {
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
        guard !wasStopped else { return }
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
        PushBridgeLock.serve(bundleID, lock: lock)
        do {
            let home = try Simctl.run(["getenv", udid, "HOME"])
            if try LongLogMessages.enable(simulatorHome: URL(fileURLWithPath: home, isDirectory: true)) {
                try PushConnection.restartService(udid: udid)
            }
            let connection = PushConnection(udid: udid)
            if try !connection.isConnected() { try connection.recover(isCancelled: { self.wasStopped }) }
            if !wasStopped { emit(.ready) }
        } catch {
            // After a stop nobody waits for the connection any more.
            if !wasStopped { failure = error }
            stop()
        }
    }

    private func deliver(app: String, type: String?, payload: Data) {
        let id = nextID
        nextID += 1
        emit(.complete, app: app, id: id, type: type, payload: String(data: payload, encoding: .utf8))
        do {
            guard try send(id: id, app: app, type: type, payload: payload, to: mailbox(of: app)) != nil else {
                emit(.notDelivered, app: app, id: id, type: type)
                return
            }
            try Simctl.run(["notify_post", udid, PushMailbox.darwinNotificationName])
        } catch {
            FileHandle.standardError.write(Data("simnap: push \(id) could not be sent: \(error)\n".utf8))
            if deliveries.last?.id != id { emit(.notDelivered, app: app, id: id, type: type) }
        }
    }

    /// Nil when the bridge was stopped. The lock covers the decision and the
    /// write, so a stop finds every message that was written.
    func send(id: Int, app: String, type: String?, payload: Data, to mailbox: PushMailbox) throws -> PushDelivery? {
        try stopLock.withLock {
            guard !isStopRequested else { return nil }
            usedMailboxes[mailbox.root] = mailbox
            let delivery = try PushDelivery(
                id: id, app: app, type: type, payload: payload, mailbox: mailbox, runID: runID,
                expiresAt: Date().addingTimeInterval(wait)
            )
            deliveries.append(delivery)
            return delivery
        }
    }

    /// Asked for each push, because a reinstall gives the app a new container.
    private func mailbox(of app: String) throws -> PushMailbox {
        let path = try Simctl.run(["get_app_container", udid, app, "data"])
        let mailbox = PushMailbox(containerURL: URL(fileURLWithPath: path, isDirectory: true))
        if !deliveries.contains(where: { $0.mailbox.root == mailbox.root }) { Self.removeLeftovers(in: mailbox) }
        return mailbox
    }

    /// Removes what earlier bridges left, except the pushes that still wait for the app.
    static func removeLeftovers(in mailbox: PushMailbox) {
        let files = FileManager.default
        try? files.removeItem(at: mailbox.started)
        try? files.removeItem(at: mailbox.completed)
        let waiting = Set(mailbox.pendingNames())
        for name in (try? files.contentsOfDirectory(atPath: mailbox.inbox.path)) ?? [] where !waiting.contains(name) {
            try? files.removeItem(at: mailbox.inbox.appendingPathComponent(name))
        }
    }

    /// Gives every push its last event. After the stop no app can take one any
    /// more, and an app that already did gets a moment to finish.
    private func finishDeliveries() {
        let deadline = Date().addingTimeInterval(Self.finishTimeout)
        advanceDeliveries()
        while deliveries.contains(where: \.wasDelivered), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            advanceDeliveries()
        }
        for delivery in deliveries {
            emit(delivery.wasDelivered ? .interrupted : .notDelivered, app: delivery.app, id: delivery.id, type: delivery.type)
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
