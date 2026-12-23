import Foundation

/// Hands the silent pushes that iOS drops in the Simulator to the app's own
/// delegate, as a device does. `simnap push-bridge` supplies them.
public enum SimulatorPush {
    /// Does nothing on a physical device, and nothing until the bridge runs.
    /// Not needed when the library is loaded into the app at launch.
    public static func start() {
        #if canImport(UIKit) && targetEnvironment(simulator)
        DispatchQueue.main.async { PushReceiver.shared.start() }
        #endif
    }
}
