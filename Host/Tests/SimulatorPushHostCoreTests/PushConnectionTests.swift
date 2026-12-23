import XCTest
@testable import SimulatorPushHostCore

final class PushConnectionTests: XCTestCase {
    func testAServiceFromBeforeTheLastWakeIsNotTrusted() {
        let wake = Date()
        XCTAssertFalse(PushConnection.isTrusted(startedAt: wake.addingTimeInterval(-1), lastWake: wake))
        XCTAssertTrue(PushConnection.isTrusted(startedAt: wake.addingTimeInterval(1), lastWake: wake))
    }
}
