import Foundation
import StoreKit

/// Runtime beta gate for triggers configured as `.beta`.
/// Production promotion ships the same binary, so a compile flag cannot gate beta behavior.
/// Beta means TestFlight (`.sandbox`), a build run from Xcode (`.xcode`), or a DEBUG build.
/// This matches Android, where a debuggable build counts as beta.
enum FeedbackDuckBetaGate {
    /// Returns true for a TestFlight, Xcode, or DEBUG build. Returns false on any error.
    static func isTestFlight() async -> Bool {
        #if DEBUG
            return true
        #else
            let environment = await environment()
            return environment == .sandbox || environment == .xcode
        #endif
    }

    /// Returns the store environment, or nil when StoreKit cannot answer.
    static func environment() async -> AppStore.Environment? {
        do {
            let result = try await AppTransaction.shared
            let transaction = try result.payloadValue
            return transaction.environment
        } catch {
            return nil
        }
    }
}
