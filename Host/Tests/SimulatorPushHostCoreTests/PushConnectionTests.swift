import XCTest
@testable import SimulatorPushHostCore

final class PushConnectionTests: XCTestCase {
    func testOnlyAPushServerCountsAsTheConnection() {
        func isConnected(to remote: String) -> Bool {
            PushConnection.hasPushServer(in: "p1\nf8\nn192.168.1.2:50000->\(remote)\n")
        }
        XCTAssertTrue(isConnected(to: "17.188.168.146:5223"))
        XCTAssertTrue(isConnected(to: "17.188.168.146:443"))
        XCTAssertTrue(isConnected(to: "[2a01:b740:a42::1]:443"))
        XCTAssertFalse(isConnected(to: "23.45.67.89:443"))
        XCTAssertFalse(isConnected(to: "17.188.168.146:80"))
        XCTAssertFalse(PushConnection.hasPushServer(in: ""))
    }

    func testAServiceFromBeforeTheLastWakeIsNotTrusted() {
        let wake = Date()
        XCTAssertFalse(PushConnection.isTrusted(startedAt: wake.addingTimeInterval(-1), lastWake: wake))
        XCTAssertTrue(PushConnection.isTrusted(startedAt: wake.addingTimeInterval(1), lastWake: wake))
    }
}
