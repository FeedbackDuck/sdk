import Foundation

/// Finds the SDK resource bundle (strings and sounds).
/// SwiftPM builds use `Bundle.module`. CocoaPods builds (Flutter fallback,
/// React Native) ship a named resource bundle. Wrapper podspecs must use one
/// of the names in `cocoaPodsBundleNames`.
enum FeedbackDuckBundle {
    static let cocoaPodsBundleNames = ["FeedbackDuckResources", "feedback_duck_resources"]

    static let resources: Bundle = {
        #if SWIFT_PACKAGE
            return .module
        #else
            let codeBundle = Bundle(for: FeedbackDuckBundleToken.self)
            let roots = [codeBundle.resourceURL, Bundle.main.resourceURL]
            for root in roots.compactMap(\.self) {
                for name in cocoaPodsBundleNames {
                    if let bundle = Bundle(url: root.appendingPathComponent("\(name).bundle")) {
                        return bundle
                    }
                }
            }
            return codeBundle
        #endif
    }()
}

private final class FeedbackDuckBundleToken {}
