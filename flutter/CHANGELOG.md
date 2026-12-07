# Changelog

All notable changes to the `feedback_duck` Flutter plugin.

## 3.1.0 - 2026-12-06

### Added

- Initial Flutter plugin bridging to native Feedback Duck iOS (SwiftUI) and Android (Jetpack Compose) SDKs.
- Pigeon typed platform-channel bridge (`FeedbackDuckHostApi` and `FeedbackDuckFlutterApi`).
- Dart API mirroring native `configure`, `present`, `setBubbleEnabled`, `setShakeEnabled`, `attachOverlay`, `detachOverlay`, and `state` (`ValueListenable` + `stateStream`).
- Full config support for `fields`, `types`, `sounds` (bundled, Flutter asset, or off), `strings`, `theme`, `publicRepo`, `bubble`, `shake`, `branding`, and `previewPlacement`.
- SwiftPM-first iOS support (`Package.swift`, `swift-tools-version: 6.0`, iOS 17) with a CocoaPods `.podspec` fallback.
- AGP 9 built-in Kotlin Android support (`compileSdk 36`, `minSdk 26`, JDK 17+, Compose).
