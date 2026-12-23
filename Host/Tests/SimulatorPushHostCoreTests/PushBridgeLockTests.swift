import SimulatorNetworkHostCore
@testable import SimulatorPushCore
import XCTest

final class PushBridgeLockTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { PushBridgeLock.file(udid: "A", in: folder) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func isServed(at date: Date = Date()) -> Bool {
        PushBridgeLock.isServed("com.example.app", at: date, file: file)
    }

    func testTheAppAndTheBridgeUseTheSameFile() throws {
        XCTAssertEqual(
            PushBridgeLock.file(udid: "A", macHome: FileManager.default.homeDirectoryForCurrentUser).path,
            PushBridgeLock.file(udid: "A", in: try SimNapSupportDirectory.locks()).path
        )
    }

    func testTheAppDeliversItsOwnPushesUnlessARunningBridgeServesIt() {
        XCTAssertFalse(isServed())
        XCTAssertFalse(PushBridgeLock.isHeld(file: file))

        let lock = open(file.path, O_CREAT | O_RDWR, 0o600)
        XCTAssertEqual(flock(lock, LOCK_EX | LOCK_NB), 0)
        XCTAssertFalse(isServed(), "a bridge that is still starting")
        XCTAssertTrue(PushBridgeLock.isHeld(file: file))
        PushBridgeLock.serve(nil, lock: lock)
        XCTAssertTrue(isServed())
        PushBridgeLock.serve("com.example.other", lock: lock)
        XCTAssertFalse(isServed())
        PushBridgeLock.serve("com.example.app", lock: lock)
        XCTAssertTrue(isServed())
        XCTAssertFalse(isServed(at: Date(timeIntervalSinceNow: -60)), "a push from before the bridge")

        close(lock)
        XCTAssertFalse(isServed(), "the bridge ended and left its text in the file")
    }

    func testLongLogMessagesAreEnabledOnceAndOtherSettingsStay() throws {
        let settings = folder.appendingPathComponent("Library/Preferences/Logging/Subsystems/com.apple.apsd.plist")
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["courier": ["Level": "Debug"]], format: .xml, options: 0).write(to: settings)

        XCTAssertTrue(try LongLogMessages.enable(simulatorHome: folder))
        XCTAssertFalse(try LongLogMessages.enable(simulatorHome: folder))
        let saved = try PropertyListSerialization.propertyList(from: Data(contentsOf: settings), format: nil) as? [String: Any]
        XCTAssertEqual(saved?.keys.sorted(), ["DEFAULT-OPTIONS", "courier"])
    }
}
