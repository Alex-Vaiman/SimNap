#if targetEnvironment(simulator) || os(macOS)
import Foundation

/// Lets the Simulator's push service log a whole payload.
///
/// A log message is cut at about 1 KB, and a push can have 4 KB. This is the
/// documented `Enable-Oversize-Messages` setting of `os_log(5)`, for the push
/// service only. It is written as a file because the `log config` of older
/// runtimes does not know it.
public enum LongLogMessages {
    /// `simulatorHome` is the data folder of the Simulator. True when the setting
    /// is new: the push service reads it when it starts, so restart it then.
    public static func enable(simulatorHome: URL) throws -> Bool {
        let file = simulatorHome
            .appendingPathComponent("Library/Preferences/Logging/Subsystems/com.apple.apsd.plist")
        let existing = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        var settings = existing ?? [:]
        var defaults = settings["DEFAULT-OPTIONS"] as? [String: Any] ?? [:]
        guard defaults["Enable-Oversize-Messages"] as? Bool != true else { return false }

        defaults["Enable-Oversize-Messages"] = true
        settings["DEFAULT-OPTIONS"] = defaults
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0)
            .write(to: file, options: .atomic)
        return true
    }
}
#endif
