import SimulatorPushCore
import XCTest
@testable import SimulatorPushHostCore

final class PushBridgeTests: XCTestCase {
    private var mailbox: PushMailbox!
    private var events: [String] = []
    private lazy var bridge = PushBridge(udid: "A") { [unowned self] event in
        events.append("\(event.event.rawValue) \(event.id ?? 0)")
    }

    override func setUp() {
        mailbox = PushMailbox(containerURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: mailbox.root)
    }

    private func send(_ id: Int) throws -> PushDelivery? {
        try bridge.send(id: id, app: "app", type: "T", payload: Data("{}".utf8), to: mailbox)
    }

    private func move(_ delivery: PushDelivery?, from: URL, to: URL) throws {
        let name = try XCTUnwrap(delivery).name
        try FileManager.default.moveItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
    }

    func testEveryPushGetsOneLastEventWhenTheBridgeEnds() throws {
        let unfinished = try send(1), finishesLate = try send(2), finished = try send(3)
        _ = try send(4)
        for push in [unfinished, finishesLate, finished] { try move(push, from: mailbox.inbox, to: mailbox.started) }
        try move(finished, from: mailbox.started, to: mailbox.completed)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            try? self.move(finishesLate, from: self.mailbox.started, to: self.mailbox.completed)
        }

        bridge.stop()
        bridge.end()
        bridge.end()
        XCTAssertEqual(events, [
            "delivered 1", "delivered 2", "delivered 3", "completed 3",
            "completed 2", "interrupted 1", "notDelivered 4"
        ])
    }

    /// As when the stream dies while the queue waits for APNs.
    func testTheEndOfTheStreamEndsAWaitOnTheQueue() {
        let bridge = bridge
        let isEnded = expectation(description: "ended")
        bridge.queue.async {
            let deadline = Date().addingTimeInterval(5)
            while !bridge.wasStopped, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        }
        DispatchQueue.global().async {
            bridge.end()
            isEnded.fulfill()
        }
        wait(for: [isEnded], timeout: 2)
    }

    func testABridgeThatWasStoppedBeforeItStartedDoesNotStart() throws {
        bridge.stop()
        XCTAssertFalse(try bridge.startStream())
    }

    func testNothingWaitsForTheAppWhenStopReturns() throws {
        try move(send(1), from: mailbox.inbox, to: mailbox.started)
        let waiting = try XCTUnwrap(try send(2))
        XCTAssertEqual(mailbox.pendingNames(), [waiting.name])

        bridge.stop()
        XCTAssertEqual(mailbox.pendingNames(), [])
    }

    func testAPushStillWaitsForTheAppWhenTheMenuGivesWay() throws {
        let menu = PushBridge(udid: "A", givesWay: true) { _ in }
        let expired = Date(timeIntervalSinceNow: -1)
        try mailbox.send(Data("{}".utf8), name: "expired.json", expiresAt: expired)
        let finished = try menu.send(id: 1, app: "app", type: "T", payload: Data("{}".utf8), to: mailbox)
        let waiting = try XCTUnwrap(try menu.send(id: 2, app: "app", type: "T", payload: Data("{}".utf8), to: mailbox))
        try move(finished, from: mailbox.inbox, to: mailbox.completed)

        menu.end()
        PushBridge.removeLeftovers(in: mailbox)
        XCTAssertEqual(mailbox.pendingNames(), [waiting.name])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: mailbox.inbox.path), [waiting.name])
        XCTAssertFalse(FileManager.default.fileExists(atPath: mailbox.completed.path))
    }

    func testAPushThatWasReadBeforeTheStopIsNotSentAfterIt() throws {
        XCTAssertNotNil(try send(1))
        bridge.stop()
        XCTAssertNil(try send(2))
        XCTAssertEqual(mailbox.pendingNames(), [])
    }
}
