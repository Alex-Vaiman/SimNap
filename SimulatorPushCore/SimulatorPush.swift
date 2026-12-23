import Foundation

/// Hands the silent pushes that iOS drops in the Simulator to the app's own
/// delegate, as a device does. It works with this package alone. While SimNap's
/// bridge is on for the app, the bridge supplies them and reports each delivery.
public enum SimulatorPush {
    /// How long a push waits when the app is in the background: 5 minutes.
    public static let defaultWait: TimeInterval = 5 * 60
    /// A shorter wait would also drop pushes of an app in the foreground, because
    /// a push needs a moment to reach it.
    public static let minimumWait: TimeInterval = 5

    /// Does nothing on a physical device. Not needed when the library is loaded
    /// into the app at launch.
    ///
    /// A push that arrives while the app is in the background is delivered when the
    /// app returns to the foreground, unless more than `wait` seconds passed, and at
    /// least 5. For a push that comes from the bridge, the bridge decides.
    public static func start(wait: TimeInterval = defaultWait) {
        #if canImport(UIKit) && targetEnvironment(simulator)
        // Also once when the library is loaded into an app that has the package.
        guard getenv("SIMNAP_PUSH_STARTED") == nil else { return }
        setenv("SIMNAP_PUSH_STARTED", "1", 1)
        DispatchQueue.main.async { PushReceiver.shared.start(wait: max(wait, minimumWait)) }
        #endif
    }
}
