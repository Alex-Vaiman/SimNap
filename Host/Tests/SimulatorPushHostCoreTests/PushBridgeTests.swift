import SimulatorPushCore
import XCTest
@testable import SimulatorPushHostCore

final class PushBridgeTests: XCTestCase {
    private var mailbox: PushMailbox!
    private let bridge = PushBridge(udid: "A") { _ in }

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

    func testABridgeThatWasStoppedBeforeItStartedDoesNotStart() throws {
        bridge.stop()
        XCTAssertFalse(try bridge.startStream())
    }

    func testNothingWaitsForTheAppWhenStopReturns() throws {
        let taken = try XCTUnwrap(try send(1))
        try FileManager.default.moveItem(
            at: mailbox.inbox.appendingPathComponent(taken.name),
            to: mailbox.started.appendingPathComponent(taken.name)
        )
        let waiting = try XCTUnwrap(try send(2))
        XCTAssertEqual(mailbox.pendingNames(), [waiting.name])

        bridge.stop()
        XCTAssertEqual(mailbox.pendingNames(), [])
        XCTAssertTrue(taken.wasTaken)
        XCTAssertFalse(waiting.wasTaken)
    }

    func testAPushThatWasReadBeforeTheStopIsNotSentAfterIt() throws {
        XCTAssertNotNil(try send(1))
        bridge.stop()
        XCTAssertNil(try send(2))
        XCTAssertEqual(mailbox.pendingNames(), [])
    }
}
