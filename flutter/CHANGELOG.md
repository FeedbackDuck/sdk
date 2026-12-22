# Changelog

All notable changes to the `feedback_duck` Flutter plugin.

## 3.3.2 - 2026-12-22

### Fixed

- Vendored Android SDK 3.3.2: a screen video shorter than 5 seconds needs a few words or a voice note, so store test robots cannot send empty reports. FeedbackDuck/sdk#43.
- Vendored Android SDK 3.3.2: the floating bubble follows the finger in right-to-left languages. FeedbackDuck/sdk#41.
- iOS: the wrapper includes the iOS fix that keeps temp video clips younger than 60 seconds. FeedbackDuck/sdk#30.

## 3.3.1 - 2026-12-14

### Fixed

- Vendored Android SDK 3.3.1: on a Firebase Test Lab device (Google Play pre-launch report), the bubble, shake, `present()`, and bubble screen recording stay off, so the robot crawler sends no empty reports. FeedbackDuck/sdk#31.
- Aligned the native package versions to 3.3.1. Before, the 3.3.0 release left them at 3.2.2.

## 3.3.0 - 2026-12-10

### Added

- `fields.videoAudio` (`bool`, default `false`) on `FeedbackDuckFields` and Pigeon `WireFields` (appended after `video`). Private repos only; `publicRepo` forces `videoAudio` off. FeedbackDuck/sdk#25.
- Vendored iOS and Android SDK 3.3.0: opt-in microphone audio inside screen video (zero mic permission when off, safe muted fallback on missing permission or denial, stop pill icon parity with live mic indicator, audio-preserving trim/re-encode, and draft `hasAudio` persistence).

### Fixed

- Vendored iOS SDK 3.3.0: long-pressing the floating duck bubble now starts screen video recording when `fields.video` is `optional`. FeedbackDuck/sdk#23.

## 3.2.2 - 2026-12-09

### Fixed

- Android: the app no longer crashes when a screen recording starts (`fields.video = optional`). The vendored Android SDK 3.2.2 registers the stop pill ViewTree owners on the popup window root. FeedbackDuck/sdk#19.

## 3.2.1 - 2026-12-09

### Fixed

- iOS: the app no longer crashes when the user allows the screen recording alert (`fields.video = optional`). The vendored iOS SDK 3.2.1 runs the ReplayKit callbacks off the main actor. FeedbackDuck/sdk#14.

## 3.2.0 - 2026-12-08

### Added

- `fields.video` with `FeedbackDuckVideoMode` (`off` or `optional`). Private repos only: it shows native H.264 screen video capture up to 30 s, with no audio track. `publicRepo` forces it off, the same as `email`, `screenshot`, and `voice`.
- Pigeon `WireVideoMode` and the `video` field on `WireFields`, appended after `voice`.

## 3.1.0 - 2026-12-06

### Added

- Initial Flutter plugin bridging to native Feedback Duck iOS (SwiftUI) and Android (Jetpack Compose) SDKs.
- Pigeon typed platform-channel bridge (`FeedbackDuckHostApi` and `FeedbackDuckFlutterApi`).
- Dart API mirroring native `configure`, `present`, `setBubbleEnabled`, `setShakeEnabled`, `attachOverlay`, `detachOverlay`, and `state` (`ValueListenable` + `stateStream`).
- Full config support for `fields`, `types`, `sounds` (bundled, Flutter asset, or off), `strings`, `theme`, `publicRepo`, `bubble`, `shake`, `branding`, and `previewPlacement`.
- SwiftPM-first iOS support (`Package.swift`, `swift-tools-version: 6.0`, iOS 17) with a CocoaPods `.podspec` fallback.
- AGP 9 built-in Kotlin Android support (`compileSdk 36`, `minSdk 26`, JDK 17+, Compose).
