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

    private func send(_ id: Int = 1) throws -> PushDelivery {
        try PushDelivery(id: id, app: "app", type: "T", payload: Data("{}".utf8), mailbox: mailbox, now: start)
    }

    private func move(_ name: String, from: URL, to: URL) throws {
        try FileManager.default.moveItem(at: from.appendingPathComponent(name), to: to.appendingPathComponent(name))
    }

    func testMessagesAreReadInTheOrderTheyWereSent() throws {
        for id in [2, 10, 1] { _ = try send(id) }
        XCTAssertEqual(mailbox.pendingNames(), ["000001.json", "000002.json", "000010.json"])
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
