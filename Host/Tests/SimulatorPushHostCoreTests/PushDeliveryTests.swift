import SimulatorPushCore
import XCTest
@testable import SimulatorPushHostCore

final class PushDeliveryTests: XCTestCase {
    private var mailbox: PushMailbox!
    private let start = Date()

    override func setUp() {
        mailbox = PushMailbox(containerURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: mailbox.root)
    }

    private func send(_ id: Int = 1, runID: String = "run") throws -> PushDelivery {
        try PushDelivery(id: id, app: "app", type: "T", payload: Data("{}".utf8), mailbox: mailbox, runID: runID, now: start)
    }

    private func move(_ name: String, from: URL, to: URL) throws {
        try FileManager.default.moveItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
    }

    func testMessagesAreReadInTheOrderTheyWereSent() throws {
        for id in [2, 10, 1] { _ = try send(id) }
        XCTAssertEqual(mailbox.pendingNames(), ["run-000001.json", "run-000002.json", "run-000010.json"])
    }

    func testADeliveredAndCompletedMessageIsReportedOnce() throws {
        var delivery = try send()
        XCTAssertEqual(delivery.advance(now: start).outcomes, [])

        try move(delivery.name, from: mailbox.inbox, to: mailbox.started)
        XCTAssertEqual(delivery.advance(now: start).outcomes, [.delivered])
        XCTAssertEqual(delivery.advance(now: start).outcomes, [])

        try move(delivery.name, from: mailbox.started, to: mailbox.completed)
        let last = delivery.advance(now: start)
        XCTAssertEqual(last.outcomes, [.completed])
        XCTAssertTrue(last.isFinished)
    }

    func testAWithdrawnMessageIsNotPendingAndATakenOneStays() throws {
        let waiting = try send(1)
        let taken = try send(2)
        try move(taken.name, from: mailbox.inbox, to: mailbox.started)
        XCTAssertTrue(waiting.withdraw())
        XCTAssertFalse(taken.withdraw())
        XCTAssertEqual(mailbox.pendingNames(), [])
    }

    /// Both bridges are of one process, as when the menu turns it off and on.
    func testALateCompletionOfAnEarlierBridgeDoesNotCompleteANewPush() throws {
        let old = try send(runID: PushBridge(udid: "A") { _ in }.runID)
        try move(old.name, from: mailbox.inbox, to: mailbox.started)
        var new = try send(runID: PushBridge(udid: "A") { _ in }.runID)
        try move(new.name, from: mailbox.inbox, to: mailbox.started)

        try move(old.name, from: mailbox.started, to: mailbox.completed)
        XCTAssertEqual(new.advance(now: start).outcomes, [.delivered])
    }

    func testAMessageLeftByABridgeThatIsGoneIsNotPending() throws {
        _ = try send()
        XCTAssertEqual(mailbox.pendingNames(now: start.addingTimeInterval(4)).count, 1)
        XCTAssertEqual(mailbox.pendingNames(now: start.addingTimeInterval(6)), [])
    }

    func testAMessageThatNoAppTookIsWithdrawn() throws {
        var delivery = try send()
        let result = delivery.advance(now: start.addingTimeInterval(6))
        XCTAssertEqual(result.outcomes, [.notDelivered])
        XCTAssertTrue(result.isFinished)
        XCTAssertEqual(mailbox.pendingNames(), [])
    }

    func testADeliveryThatDidNotFinishIsInterruptedAndNeverPendingAgain() throws {
        var delivery = try send()
        try move(delivery.name, from: mailbox.inbox, to: mailbox.started)
        let result = delivery.advance(now: start.addingTimeInterval(31))
        XCTAssertEqual(result.outcomes, [.delivered, .interrupted])
        XCTAssertTrue(result.isFinished)
        XCTAssertEqual(mailbox.pendingNames(), [])
    }
}
