import Foundation
import SimulatorNetworkHostCore

enum Simctl {
    @discardableResult
    static func run(_ arguments: [String]) throws -> String {
        try SimulatorNetworkHostCore.runSimctl(arguments).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
