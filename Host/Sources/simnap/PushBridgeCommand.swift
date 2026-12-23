import ArgumentParser
import Foundation
import SimulatorPushCore
import SimulatorPushHostCore

struct PushBridgeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "push-bridge",
        abstract: "Deliver the silent pushes that iOS drops in the Simulator to its apps.",
        discussion: """
        Runs until it is interrupted, and prints one JSON object per line: 'ready', then for each \
        silent push 'complete', 'incomplete' or 'unreadable', and for a complete one 'delivered' and \
        'completed', or 'notDelivered' or 'interrupted'. A push waits until the app is in \
        the foreground. The app must call SimulatorPush.start(), or be launched with libSimulatorPush.dylib. iOS delivers visible pushes by itself.
        """
    )

    @Option(name: .customLong("device"), help: "Exact Simulator UDID.")
    var device: String

    @Option(name: .customLong("app"), help: "Bundle ID. Without it, the pushes of every app are delivered.")
    var app: String?

    @Option(name: .customLong("type-path"), help: "Where the payload holds the type of the push, for example data.type.")
    var typePath: String?

    @Option(help: "Seconds that a push waits for its app to come to the foreground, at least 5.")
    var wait: Double = SimulatorPush.defaultWait

    func run() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bridge = PushBridge(udid: device, bundleID: app, typePath: typePath, wait: wait) { event in
            guard let line = try? encoder.encode(event) else { return }
            FileHandle.standardOutput.write(line + Data("\n".utf8))
        }

        var wasStopped = false
        let sources = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                wasStopped = true
                bridge.stop()
            }
            source.resume()
            return source
        }
        // A script that was killed cannot stop the bridge it started, and the
        // bridge would then block the next one.
        let isChild = getppid() != 1
        let orphanCheck = DispatchSource.makeTimerSource(queue: .global())
        orphanCheck.schedule(deadline: .now() + 1, repeating: 1)
        orphanCheck.setEventHandler {
            guard isChild, getppid() == 1 else { return }
            wasStopped = true
            bridge.stop()
        }
        orphanCheck.resume()

        let status = try bridge.run()
        withExtendedLifetime((sources, orphanCheck)) {}
        guard wasStopped else {
            throw CLIError.message("The Simulator's log stream ended by itself (exit code \(status)).")
        }
    }
}

struct PushLibrary: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "push-library",
        abstract: "Print the path of libSimulatorPush.dylib, to load into an app that does not link SimulatorPushCore."
    )

    func run() throws {
        let library = URL(fileURLWithPath: Bundle.main.executablePath ?? "")
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
            .appendingPathComponent("../Resources/libSimulatorPush.dylib")
            .standardizedFileURL
        guard FileManager.default.fileExists(atPath: library.path) else {
            throw CLIError.message("Only the installed SimNap.app has the library. In a checkout, run Scripts/build-push-library.sh.")
        }
        print(library.path)
    }
}
