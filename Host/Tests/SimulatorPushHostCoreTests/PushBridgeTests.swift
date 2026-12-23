import XCTest
@testable import SimulatorPushHostCore

final class PushBridgeTests: XCTestCase {
    func testABridgeThatWasStoppedBeforeItStartedDoesNotStart() throws {
        let bridge = PushBridge(udid: "A") { _ in }
        bridge.stop()
        XCTAssertFalse(try bridge.startStream())
    }
}
