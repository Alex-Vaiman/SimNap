import Foundation
import SimulatorNetworkHostCore

public enum PushConnectionError: Error, CustomStringConvertible {
    case notConnected(String)

    public var description: String {
        switch self {
        case .notConnected(let udid):
            return "Simulator \(udid) did not connect to Apple's push service. Check the internet connection of this Mac."
        }
    }
}

/// The connection of one Simulator to Apple's push service (APNs).
///
/// After the Mac sleeps, the Simulator's push service can stay disconnected for
/// hours. A restart of that service fixes it, and the apps keep running.
public struct PushConnection: Sendable {
    static let service = "user/foreground/com.apple.apsd"
    private static let timeout: TimeInterval = 30

    private let udid: String

    public init(udid: String) {
        self.udid = udid
    }

    public func isConnected() throws -> Bool {
        let output = try Simctl.run(["spawn", udid, "launchctl", "print", Self.service])
        guard
            let line = output.split(separator: "\n").first(where: { $0.contains("\tpid = ") }),
            let pid = line.split(separator: " ").last.flatMap({ pid_t($0) }),
            let startedAt = Self.startTime(of: pid)
        else { return false }
        // An old connection can look open after sleep when it is not, so one
        // from before the last wake is never trusted.
        guard Self.isTrusted(startedAt: startedAt, lastWake: Self.lastWake()) else { return false }
        // lsof fails when nothing matches.
        let sockets = try? SimulatorNetworkHostCore.run(
            executable: "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-p", "\(pid)", "-iTCP", "-sTCP:ESTABLISHED", "-Fn"]
        )
        return Self.hasPushServer(in: sockets ?? "")
    }

    /// Restarts the push service and waits until it is connected, or until the
    /// caller no longer needs it.
    public func recover(isCancelled: () -> Bool = { false }) throws {
        try Self.restartService(udid: udid)
        let deadline = Date().addingTimeInterval(Self.timeout)
        while try !isCancelled() && !isConnected() {
            guard Date() < deadline else { throw PushConnectionError.notConnected(udid) }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    static func restartService(udid: String) throws {
        try Simctl.run(["spawn", udid, "launchctl", "kickstart", "-k", service])
    }

    /// The service can have other connections, for example to fetch its settings.
    /// Apple's push servers answer on port 5223, or on 443 when a network blocks
    /// it, and then only an address of Apple's push network counts.
    /// https://support.apple.com/102266
    static func hasPushServer(in lsofOutput: String) -> Bool {
        lsofOutput.split(separator: "\n").contains { line in
            guard line.hasPrefix("n"), let arrow = line.range(of: "->") else { return false }
            let remote = line[arrow.upperBound...]
            if remote.hasSuffix(":5223") { return true }
            return remote.hasSuffix(":443") && pushNetworks.contains(where: remote.hasPrefix)
        }
    }

    private static let pushNetworks = [
        "17.", "[2620:149:a44:", "[2403:300:a42:", "[2403:300:a51:", "[2a01:b740:a42:"
    ]

    static func isTrusted(startedAt: Date, lastWake: Date) -> Bool {
        startedAt > lastWake
    }

    private static func startTime(of pid: pid_t) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return date(info.kp_proc.p_starttime)
    }

    /// 1970 when the Mac did not sleep since it started.
    private static func lastWake() -> Date {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        sysctlbyname("kern.waketime", &time, &size, nil, 0)
        return date(time)
    }

    private static func date(_ time: timeval) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_usec) / 1_000_000)
    }
}
