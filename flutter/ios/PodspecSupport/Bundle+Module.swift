#if !SWIFT_PACKAGE
    import Foundation

    private final class FeedbackDuckCocoaPodsBundleToken {}

    extension Bundle {
        /// CocoaPods fallback for SwiftPM's synthesized `Bundle.module`.
        static let module: Bundle = {
            let bundleName = "feedback_duck_resources"
            let tokenBundle = Bundle(for: FeedbackDuckCocoaPodsBundleToken.self)
            let candidates = [Bundle.main.resourceURL, tokenBundle.resourceURL, Bundle.main.bundleURL]
            for candidate in candidates {
                guard let bundleURL = candidate?.appendingPathComponent("\(bundleName).bundle"),
                      let bundle = Bundle(url: bundleURL)
                else { continue }
                return bundle
            }
            return tokenBundle
        }()
    }
#endif
