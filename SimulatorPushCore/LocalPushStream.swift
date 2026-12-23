#if canImport(UIKit) && targetEnvironment(simulator)
import Foundation

/// Reads the app's own pushes from the log of the Simulator's push service, from
/// inside the app. So nothing has to be installed on the Mac.
///
/// The `log` tool that it starts is in the process group of the app, and the
/// Simulator ends the whole group with the app.
struct LocalPushStream {
    private let environment: [String: String]
    private let runtime: String
    private let simulatorHome: URL
    private let bridgeLock: URL
    private let bundleID: String
    private let parser = PushLogParser(typePath: nil)
    private let timestamps: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return formatter
    }()

    init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard
            let runtime = environment["SIMULATOR_ROOT"],
            let simulatorHome = environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"],
            let macHome = environment["SIMULATOR_HOST_HOME"],
            let udid = environment["SIMULATOR_UDID"],
            let bundleID = Bundle.main.bundleIdentifier
        else { return nil }
        // What Xcode loads into the app does not belong in the tools.
        let ofTheApp = ["DYLD_INSERT_LIBRARIES", "DYLD_LIBRARY_PATH", "DYLD_FRAMEWORK_PATH"]
        self.environment = environment.filter { !ofTheApp.contains($0.key) }
        self.runtime = runtime
        self.simulatorHome = URL(fileURLWithPath: simulatorHome, isDirectory: true)
        self.bridgeLock = PushBridgeLock.file(udid: udid, macHome: URL(fileURLWithPath: macHome, isDirectory: true))
        self.bundleID = bundleID
    }

    /// Calls `onPush` with every whole silent push of this app that no bridge
    /// delivers, and when it arrived.
    func start(onPush: @escaping (Data, Date) -> Void) {
        Thread.detachNewThread {
            var ends: [Int32] = [0, 0]
            guard pipe(&ends) == 0 else { return }
            let log = spawn("/usr/bin/log", PushLogParser.logArguments, output: ends[1])
            close(ends[1])
            guard let log = log, let file = fdopen(ends[0], "r") else {
                NSLog("SimNap: silent pushes are off, because the push log could not be read.")
                close(ends[0])
                return
            }
            var line: UnsafeMutablePointer<CChar>?
            var capacity = 0
            var length = getline(&line, &capacity, file)
            while length > 0, let bytes = line {
                handle(Data(bytes: bytes, count: length), onPush: onPush)
                length = getline(&line, &capacity, file)
            }
            free(line)
            fclose(file)
            waitpid(log, nil, 0)
            NSLog("SimNap: silent pushes are off until the next launch, because the push log ended.")
        }
    }

    private func handle(_ line: Data, onPush: (Data, Date) -> Void) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            // The stream announces its filter in plain text once it is running.
            if line.starts(with: Data("Filtering".utf8)) { enableLongMessages() }
            return
        }
        guard
            let message = record["eventMessage"] as? String,
            let (app, push) = parser.parse(message),
            app == bundleID
        else { return }
        let arrivedAt = (record["timestamp"] as? String).flatMap(timestamps.date(from:)) ?? Date()
        guard !PushBridgeLock.isServed(bundleID, at: arrivedAt, file: bridgeLock) else { return }
        switch push {
        case .visible:
            return
        case .incomplete, .unreadable:
            NSLog("SimNap: a silent push arrived, but its content was cut. It was not delivered.")
        case .complete(_, let payload, _):
            onPush(payload, arrivedAt)
        }
    }

    private func enableLongMessages() {
        guard (try? LongLogMessages.enable(simulatorHome: simulatorHome)) == true else { return }
        // It takes a few seconds, and pushes are read in the meantime.
        DispatchQueue.global().async {
            guard let restart = spawn(
                "/bin/launchctl", ["launchctl", "kickstart", "-k", "user/foreground/com.apple.apsd"], output: nil
            ) else { return }
            waitpid(restart, nil, 0)
        }
    }

    /// Starts a tool of the Simulator's runtime.
    private func spawn(_ tool: String, _ arguments: [String], output: Int32?) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0)
        }
        if let output = output { posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO) }

        // The tool gets nothing else that the app has open.
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        var argv = arguments.map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        return posix_spawn(&pid, runtime + tool, &actions, &attributes, &argv, &envp) == 0 ? pid : nil
    }
}
#endif
