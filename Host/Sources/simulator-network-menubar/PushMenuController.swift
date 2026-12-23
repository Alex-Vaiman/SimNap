import AppKit
import SimulatorPushHostCore

/// The push lines of each Simulator in the menu: the silent push bridge and the
/// connection to APNs. Both are on for every booted Simulator, so the lines only
/// show the state.
@MainActor
final class PushMenuController {
    private enum Line: Int, CaseIterable { case bridge = 1, connection }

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

    private var bridges: [String: PushBridge] = [:]
    /// Simulators that a bridge from outside the menu serves.
    private var servedElsewhere: Set<String> = []
    private var connections: [String: Connection] = [:]
    private var checking: Set<String> = []

    // MARK: - Menu

    func addItems(to menu: NSMenu, udid: String) {
        let divider = NSMenuItem()
        divider.view = LabeledDivider("Read-only")
        menu.addItem(divider)
        for line in Line.allCases {
            let item = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
            item.tag = line.rawValue
            item.isEnabled = false
        }
        updateItems(in: menu, udid: udid)
    }

    func updateItems(in menu: NSMenu, udid: String) {
        let bridge = bridges[udid] != nil ? "Enabled" : servedElsewhere.contains(udid) ? "Used by the CLI" : "Disabled"
        menu.item(withTag: Line.bridge.rawValue)?.title = "Silent Push Bridge — \(bridge)"
        menu.item(withTag: Line.connection.rawValue)?.title = (connections[udid] ?? .unknown).title
    }

    // MARK: - Bridge

    /// Called again and again, so it also turns a bridge on again that ended by
    /// itself or that gave way to the CLI.
    func turnOn(udids: [String]) {
        for udid in udids where bridges[udid] == nil {
            if (try? PushBridge.isRunning(udid: udid)) == true {
                servedElsewhere.insert(udid)
            } else {
                servedElsewhere.remove(udid)
                start(udid: udid)
            }
        }
    }

    private func start(udid: String) {
        connections[udid] = .unknown
        let bridge = PushBridge(udid: udid, givesWay: true) { [weak self] event in
            guard event.event == .ready else { return }
            Task { @MainActor [weak self] in self?.set(.connected, for: udid) }
        }
        bridges[udid] = bridge
        // `run()` blocks for as long as the bridge is on.
        Thread.detachNewThread { [weak self] in
            // It is tried again a few seconds later, so a failure needs no message.
            _ = try? bridge.run()
            Task { @MainActor [weak self] in self?.bridgeEnded(bridge, udid: udid) }
        }
    }

    private func bridgeEnded(_ bridge: PushBridge, udid: String) {
        guard bridges[udid] === bridge else { return }
        bridges[udid] = nil
        onChange()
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

    private func check(udid: String, recovers: Bool) {
        guard checking.insert(udid).inserted else { return }
        Task {
            let isConnected = await Task.detached { (try? PushConnection(udid: udid).isConnected()) ?? false }.value
            checking.remove(udid)
            guard connections[udid] != .recovering else { return }
            set(isConnected ? .connected : .disconnected, for: udid)
            if !isConnected, recovers, bridges[udid] != nil { recover(udid: udid) }
        }
    }

    private func recover(udid: String) {
        guard connections[udid] != .recovering else { return }
        set(.recovering, for: udid)
        Task {
            let isConnected = await Task.detached { (try? PushConnection(udid: udid).recover()) != nil }.value
            set(isConnected ? .connected : .disconnected, for: udid)
        }
    }

    private func set(_ connection: Connection, for udid: String) {
        guard connections[udid] != connection else { return }
        connections[udid] = connection
        onChange()
    }
}
