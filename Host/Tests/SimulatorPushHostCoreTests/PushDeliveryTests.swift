import SimulatorPushCore
import XCTest
@testable import SimulatorPushHostCore

final class PushDeliveryTests: XCTestCase {
    private var mailbox: PushMailbox!
    private var start = Date()

    override func setUp() {
        start = Date()
        mailbox = PushMailbox(containerURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: mailbox.root)
    }

    private func send(_ id: Int = 1, runID: String = "run") throws -> PushDelivery {
        try PushDelivery(id: id, app: "app", type: "T", payload: Data("{}".utf8), mailbox: mailbox, runID: runID, expiresAt: start.addingTimeInterval(60))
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
        XCTAssertEqual(mailbox.pendingNames(now: start.addingTimeInterval(59)).count, 1)
        XCTAssertEqual(mailbox.pendingNames(now: start.addingTimeInterval(61)), [])
    }

    func testAMessageThatNoAppTookIsWithdrawn() throws {
        var delivery = try send()
        let result = delivery.advance(now: start.addingTimeInterval(61))
        XCTAssertEqual(result.outcomes, [.notDelivered])
        XCTAssertTrue(result.isFinished)
        XCTAssertEqual(mailbox.pendingNames(), [])
    }

    func testADeliveryThatDidNotFinishIsInterruptedAndNeverPendingAgain() throws {
        var delivery = try send()
        try move(delivery.name, from: mailbox.inbox, to: mailbox.started)
        // The app came back late, and then has the whole 30 seconds.
        XCTAssertEqual(delivery.advance(now: start.addingTimeInterval(50)).outcomes, [.delivered])
        XCTAssertEqual(delivery.advance(now: start.addingTimeInterval(79)).outcomes, [])
        let result = delivery.advance(now: start.addingTimeInterval(81))
        XCTAssertEqual(result.outcomes, [.interrupted])
        XCTAssertTrue(result.isFinished)
        XCTAssertEqual(mailbox.pendingNames(), [])
    }
}
