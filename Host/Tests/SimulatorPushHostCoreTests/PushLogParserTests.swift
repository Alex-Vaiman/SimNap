import XCTest
@testable import SimulatorPushHostCore

final class PushLogParserTests: XCTestCase {
    private let parser = PushLogParser(typePath: "data.type")

    private func line(_ payload: String) -> String {
        "<APSCourier: 0x1>: Received message for enabled topic 'com.example.app' onInterface: WiFi "
            + "with payload '\(payload)' with priority 5 for device token: NO isProxyMessage: NO"
    }

    private func silent(_ data: String, id: String = "m-1") -> String {
        "{\n    aps =     {\n        \"content-available\" = 1;\n    };\n    data = \"\(data)\";\n"
            + "    \"gcm.message_id\" = \"\(id)\";\n}"
    }

    func testACompletePushKeepsItsContentAndNamesItsApp() throws {
        let data = #"{\"type\":\"TaskChanged\",\"count\":2,\"name\":\"\U05e9\U05dc\U05d5\U05dd it's\"}"#
        let (app, push) = try XCTUnwrap(parser.parse(line(silent(data))))
        guard case .complete(let type, let payload, let id) = push else { return XCTFail("\(push)") }
        XCTAssertEqual(app, "com.example.app")
        XCTAssertEqual(type, "TaskChanged")
        XCTAssertEqual(id, "m-1")

        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual((body["aps"] as? [String: Any])?["content-available"] as? Int, 1)
        XCTAssertEqual(body["data"] as? String, #"{"type":"TaskChanged","count":2,"name":"שלום it's"}"#)
    }

    func testThePayloadEndsAtTheLastMarker() throws {
        let data = #"{\"type\":\"T\",\"text\":\"}' with priority 1\"}"#
        guard case .complete(let type, _, _) = parser.parse(line(silent(data)))?.push else { return XCTFail() }
        XCTAssertEqual(type, "T")
    }

    func testACutPushKeepsOnlyItsType() {
        let whole = line(silent(#"{\"type\":\"TaskChanged\",\"text\":\"a long text\"}"#))
        let cut = String(whole[..<whole.range(of: "a long")!.upperBound])
        XCTAssertEqual(parser.parse(cut)?.push, .incomplete(type: "TaskChanged"))
    }

    func testBrokenJSONInsideAWholePayloadIsIncomplete() {
        XCTAssertEqual(
            parser.parse(line(silent(#"{\"type\":\"TaskChanged\",\"text\":"#)))?.push,
            .incomplete(type: "TaskChanged")
        )
    }

    func testACutTypeIsNotReported() {
        let whole = line(silent(#"{\"type\":\"TaskChanged\"}"#))
        let cut = String(whole[..<whole.range(of: "TaskCh")!.upperBound])
        XCTAssertEqual(parser.parse(cut)?.push, .unreadable)
    }

    func testVisiblePushesAreLeftToIOSEvenWhenCut() {
        let visible = line("{\n    aps =     {\n        alert =         {\n            body = Hello;\n        };\n        \"content-available\" = 1;\n    };\n    data = \"{\\\"type\\\":\\\"T\\\"}\";\n}")
        XCTAssertEqual(parser.parse(visible)?.push, .visible)
        XCTAssertEqual(parser.parse(String(visible.dropLast(60)))?.push, .visible)
    }

    func testAPushWithoutATypeIsStillComplete() {
        for parser in [PushLogParser(typePath: nil), PushLogParser(typePath: "kind")] {
            guard case .complete(nil, _, _) = parser.parse(line(silent(#"{\"type\":\"T\"}"#)))?.push else {
                return XCTFail()
            }
        }
    }

    func testOtherLinesAreIgnored() {
        XCTAssertNil(parser.parse("SimpleTimer has fired"))
    }
}
