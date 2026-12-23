#if targetEnvironment(simulator) || os(macOS)
import Foundation

/// One push as the Simulator's push service logged it.
public enum CapturedPush: Equatable {
    /// The whole payload was read. `payload` is JSON. `type` is nil when no type
    /// path was given or the payload has nothing there.
    case complete(type: String?, payload: Data, messageID: String?)
    /// The type was read, but content is missing.
    case incomplete(type: String)
    /// Content is missing, and the type could not be read either.
    case unreadable
    /// iOS delivers a visible push by itself.
    case visible
}

/// Reads pushes from the text that `apsd` logs.
///
/// The payload is a printed dictionary, so top-level numbers and booleans come
/// back as strings. `aps.content-available` is restored to an integer. Values
/// inside a field that is itself a JSON string keep their types.
public struct PushLogParser {
    /// What prints the pushes of a Simulator, one JSON object per line.
    public static let logArguments = [
        "log", "stream", "--style", "ndjson", "--predicate",
        "process == \"apsd\" AND eventMessage CONTAINS \"Received message for enabled topic\""
    ]

    private let typePath: [String]

    /// `typePath` is where the type is, for example `data.type`. A step into a
    /// field that holds JSON as text is allowed.
    public init(typePath: String?) {
        self.typePath = (typePath ?? "").split(separator: ".").map(String.init)
    }

    /// The bundle ID of the app and its push, or nil for a line that is not one.
    public func parse(_ message: String) -> (bundleID: String, push: CapturedPush)? {
        guard
            let topic = message.range(of: "Received message for enabled topic '"),
            let topicEnd = message.range(of: "'", range: topic.upperBound..<message.endIndex),
            let start = message.range(of: "with payload '", range: topicEnd.upperBound..<message.endIndex)
        else { return nil }
        let bundleID = String(message[topic.upperBound..<topicEnd.lowerBound])
        return (bundleID, push(in: message[start.upperBound...]))
    }

    private func push(in rest: Substring) -> CapturedPush {
        // The last one: the same words can be inside the payload.
        if let end = rest.range(of: "}' with priority", options: .backwards),
           let payload = dictionary(from: String(rest[..<end.lowerBound]) + "}") {
            guard isSilent(payload) else { return .visible }
            if let type = try? type(in: payload), let data = json(from: payload) {
                return .complete(type: type.value, payload: data, messageID: payload["gcm.message_id"] as? String)
            }
        }
        return partial(String(rest))
    }

    private func dictionary(from text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private func isSilent(_ payload: [String: Any]) -> Bool {
        guard let aps = payload["aps"] as? [String: Any] else { return false }
        return aps["content-available"].map { "\($0)" } == "1"
            && aps["alert"] == nil && aps["sound"] == nil && aps["badge"] == nil
    }

    private func json(from payload: [String: Any]) -> Data? {
        var restored = payload
        if var aps = payload["aps"] as? [String: Any] {
            aps["content-available"] = 1
            restored["aps"] = aps
        }
        guard JSONSerialization.isValidJSONObject(restored) else { return nil }
        return try? JSONSerialization.data(withJSONObject: restored, options: [.sortedKeys])
    }

    private struct TypeField { let value: String? }

    /// Throws when a field on the way to the type is JSON that does not parse.
    private func type(in payload: [String: Any]) throws -> TypeField {
        var current: Any = payload
        for key in typePath {
            if let text = current as? String {
                current = try JSONSerialization.jsonObject(with: Data(text.utf8))
            }
            guard let next = (current as? [String: Any])?[key] else { return TypeField(value: nil) }
            current = next
        }
        return TypeField(value: typePath.isEmpty ? nil : current as? String)
    }

    /// The type from a payload that was cut or is not valid.
    private func partial(_ text: String) -> CapturedPush {
        // A cut visible push is still visible: `aps` is printed first.
        let aps = text.components(separatedBy: "};").first ?? text
        for key in ["alert", "sound", "badge"] where aps.range(of: "\\b\(key) =", options: .regularExpression) != nil {
            return .visible
        }

        var remaining = Substring(text.replacingOccurrences(of: "\\\"", with: "\""))
        for key in typePath.dropLast() {
            guard let range = remaining.range(of: key) else { return .unreadable }
            remaining = remaining[range.upperBound...]
        }
        guard let last = typePath.last else { return .unreadable }
        let pattern = "\"?\(NSRegularExpression.escapedPattern(for: last))\"?\\s*[:=]\\s*\"?([A-Za-z0-9_.-]+)[\";,]"
        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: String(remaining), range: NSRange(remaining.startIndex..., in: remaining)
            ),
            let range = Range(match.range(at: 1), in: String(remaining))
        else { return .unreadable }
        return .incomplete(type: String(String(remaining)[range]))
    }
}
#endif
