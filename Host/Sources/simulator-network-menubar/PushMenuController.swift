import AppKit
import SimulatorPushHostCore

/// The push items of each Simulator in the menu: the silent push bridge and the
/// connection to APNs. Both are on for every booted Simulator, until the user
/// turns the bridge of one off.
@MainActor
final class PushMenuController: NSObject {
    private enum Connection {
        case unknown, connected, disconnected, recovering

        var title: String {
            switch self {
            case .unknown: return "APNs — Checking"
            case .connected: return "APNs — Connected"
            case .disconnected: return "APNs — Disconnected"
            case .recovering: return "APNs — Recovering"
            }
        }
    }

    var onChange: () -> Void = {}
    var onError: (String) -> Void = { _ in }

    private var bridges: [String: PushBridge] = [:]
    private var turnedOff: Set<String> = []
    /// Simulators that a bridge from outside the menu serves.
    private var servedElsewhere: Set<String> = []
    private var connections: [String: Connection] = [:]
    private var checking: Set<String> = []

    // MARK: - Menu

    func addItems(to menu: NSMenu, udid: String) {
        for action in [#selector(toggleBridge(_:)), #selector(reconnect(_:))] {
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = udid
            menu.addItem(item)
        }
        updateItems(in: menu, udid: udid)
    }

    func updateItems(in menu: NSMenu, udid: String) {
        for item in menu.items {
            if item.action == #selector(toggleBridge(_:)) {
                let isServedElsewhere = servedElsewhere.contains(udid)
                let state = bridges[udid] != nil ? "Enabled" : isServedElsewhere ? "Used by the CLI" : "Disabled"
                item.title = "Silent Push Bridge — \(state)"
                item.isEnabled = bridges[udid] != nil || !isServedElsewhere
            } else if item.action == #selector(reconnect(_:)) {
                let connection = connections[udid] ?? .unknown
                item.title = connection.title
                // Clicking it reconnects, so it is active only when there is something to fix.
                item.isEnabled = connection == .disconnected
            }
        }
    }

    // MARK: - Bridge

    @objc private func toggleBridge(_ sender: NSMenuItem) {
        guard let udid = sender.representedObject as? String else { return }
        if let bridge = bridges.removeValue(forKey: udid) {
            turnedOff.insert(udid)
            bridge.stop()
        } else {
            turnedOff.remove(udid)
            start(udid: udid, reportsFailure: true)
        }
        onChange()
    }

    /// Called again and again, so it also turns a bridge on again that ended by
    /// itself or that gave way to the CLI.
    func turnOn(udids: [String]) {
        for udid in udids where bridges[udid] == nil && !turnedOff.contains(udid) {
            if (try? PushBridge.isRunning(udid: udid)) == true {
                servedElsewhere.insert(udid)
            } else {
                servedElsewhere.remove(udid)
                start(udid: udid, reportsFailure: false)
            }
        }
    }

    private func start(udid: String, reportsFailure: Bool) {
        connections[udid] = .unknown
        let bridge = PushBridge(udid: udid, givesWay: true) { [weak self] event in
            guard event.event == .ready else { return }
            Task { @MainActor [weak self] in self?.set(.connected, for: udid) }
        }
        bridges[udid] = bridge
        // `run()` blocks for as long as the bridge is on.
        Thread.detachNewThread { [weak self] in
            var message: String?
            do {
                _ = try bridge.run()
            } catch {
                message = String(describing: error)
            }
            let failure = reportsFailure ? message : nil
            Task { @MainActor [weak self] in self?.bridgeEnded(bridge, udid: udid, failure: failure) }
        }
    }

    private func bridgeEnded(_ bridge: PushBridge, udid: String, failure: String?) {
        // Turned off from the menu, or replaced since.
        guard bridges[udid] === bridge else { return }
        bridges[udid] = nil
        onChange()
        if let failure { onError(failure) }
    }

    func stopAll() {
        bridges.values.forEach { $0.stop() }
    }

    // MARK: - APNs

    /// A Simulator with the bridge on is reconnected without a click, for
    /// example after the Mac slept.
    func keepConnected() {
        for udid in bridges.keys where connections[udid] == .connected || connections[udid] == .disconnected {
            check(udid: udid, recovers: true)
        }
    }

    func refresh(udids: [String]) {
        for udid in udids where connections[udid] != .recovering {
            check(udid: udid, recovers: false)
        }
    }

    @objc private func reconnect(_ sender: NSMenuItem) {
        guard let udid = sender.representedObject as? String else { return }
        recover(udid: udid, reportsFailure: true)
    }

    private func check(udid: String, recovers: Bool) {
        guard checking.insert(udid).inserted else { return }
        Task {
            let isConnected = await Task.detached { (try? PushConnection(udid: udid).isConnected()) ?? false }.value
            checking.remove(udid)
            guard connections[udid] != .recovering else { return }
            set(isConnected ? .connected : .disconnected, for: udid)
            if !isConnected, recovers, bridges[udid] != nil { recover(udid: udid, reportsFailure: false) }
        }
    }

    private func recover(udid: String, reportsFailure: Bool) {
        guard connections[udid] != .recovering else { return }
        set(.recovering, for: udid)
        Task {
            let failure = await Task.detached { () -> String? in
                do {
                    try PushConnection(udid: udid).recover()
                    return nil
                } catch {
                    return String(describing: error)
                }
            }.value
            set(failure == nil ? .connected : .disconnected, for: udid)
            if let failure, reportsFailure { onError(failure) }
        }
    }

    private func set(_ connection: Connection, for udid: String) {
        guard connections[udid] != connection else { return }
        connections[udid] = connection
        onChange()
    }
}
