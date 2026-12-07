import Foundation

/// Builds the five diagnostics fields from the bundle, the process, and the locale.
/// It never reads a device ID, a device model, or a log.
enum FeedbackDuckDiagnosticsBuilder {
    static let platform = "ios"

    static func make(
        bundle: Bundle = .main,
        processInfo: ProcessInfo = .processInfo,
        locale: Locale = .current
    ) -> FeedbackDiagnostics {
        let version = processInfo.operatingSystemVersion
        let osVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return FeedbackDiagnostics(
            platform: platform,
            osVersion: clamp(osVersion, to: FeedbackDuckContract.maximumDiagnosticLength),
            appVersion: clamp(
                infoValue("CFBundleShortVersionString", in: bundle),
                to: FeedbackDuckContract.maximumDiagnosticLength
            ),
            build: clamp(
                infoValue("CFBundleVersion", in: bundle),
                to: FeedbackDuckContract.maximumDiagnosticLength
            ),
            locale: clamp(locale.identifier(.bcp47), to: FeedbackDuckContract.maximumLocaleLength)
        )
    }

    /// Trims, then clamps by Unicode code point. The server counts code points.
    /// An empty value becomes `unknown`.
    static func clamp(_ value: String, to limit: Int) -> String {
        FeedbackDuckText.clamp(value, to: limit)
    }

    private static func infoValue(_ key: String, in bundle: Bundle) -> String {
        (bundle.object(forInfoDictionaryKey: key) as? String) ?? ""
    }
}
