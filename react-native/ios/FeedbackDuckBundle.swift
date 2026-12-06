import Foundation

private final class FeedbackDuckResourcesToken {}

extension Bundle {
    /// CocoaPods resource bundle shim for vendored SwiftPM sources that read `Bundle.module`.
    static let module: Bundle = {
        let bundleName = "FeedbackDuckResources"
        let candidates: [Bundle?] = [
            Bundle(for: FeedbackDuckResourcesToken.self),
            Bundle.main,
        ]
        for candidate in candidates {
            if let resourceURL = candidate?.url(forResource: bundleName, withExtension: "bundle"),
               let bundle = Bundle(url: resourceURL) {
                return bundle
            }
        }
        return Bundle(for: FeedbackDuckResourcesToken.self)
    }()
}
