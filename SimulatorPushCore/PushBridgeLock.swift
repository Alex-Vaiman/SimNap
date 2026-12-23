#if targetEnvironment(simulator) || os(macOS)
import Foundation

/// Decides who delivers a push: the bridge on the Mac or the app itself.
///
/// A bridge holds this lock for as long as it runs, and writes in the file which
/// app it serves. The app delivers its own pushes when no bridge serves it. The
/// system releases the lock when the bridge ends in any way, also in a crash.
public enum PushBridgeLock {
    private static let everyApp = "*"

    /// `locks` is SimNap's lock folder on the Mac.
    public static func file(udid: String, in locks: URL) -> URL {
        locks.appendingPathComponent("\(udid).push.lock")
    }

    /// The same file as the app sees it, from the home folder of the Mac's user.
    static func file(udid: String, macHome: URL) -> URL {
        file(udid: udid, in: macHome.appendingPathComponent(
            "Library/Caches/com.simnap.simulator-network/locks", isDirectory: true
        ))
    }

    /// For the holder of the lock. Until this call the app still delivers by itself.
    public static func serve(_ bundleID: String?, lock: Int32) {
        write(bundleID ?? everyApp, to: lock)
    }

    /// For a new holder of the lock: what an earlier bridge wrote no longer counts.
    public static func clear(lock: Int32) {
        write("", to: lock)
    }

    /// Whether a bridge holds the lock, for any app.
    public static func isHeld(file: URL) -> Bool {
        let lock = open(file.path, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else { return false }
        defer { close(lock) }
        return flock(lock, LOCK_SH | LOCK_NB) != 0
    }

    /// Whether a bridge delivers a push that arrived at `date`. An app that was
    /// paused can read a push from before the bridge, which the bridge never saw.
    static func isServed(_ bundleID: String, at date: Date, file: URL) -> Bool {
        let lock = open(file.path, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else { return false }
        defer { close(lock) }
        guard flock(lock, LOCK_SH | LOCK_NB) != 0 else { return false }
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard let servedSince = attributes?[.modificationDate] as? Date, date >= servedSince else { return false }
        let served = try? String(contentsOf: file, encoding: .utf8)
        return served == everyApp || served == bundleID
    }

    private static func write(_ text: String, to lock: Int32) {
        ftruncate(lock, 0)
        pwrite(lock, text, text.utf8.count, 0)
    }
}
#endif
