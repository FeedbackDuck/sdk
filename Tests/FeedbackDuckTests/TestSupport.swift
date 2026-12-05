import Foundation

/// Shared constants for tests. Tests never call a real network.
enum TestSupport {
    /// A neutral https URL for configs and clients. It never resolves in tests.
    static let endpoint = URL(string: "https://feedback.example.com/v1/feedback")!
}
