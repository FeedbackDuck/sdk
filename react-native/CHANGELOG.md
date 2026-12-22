# Changelog

All notable changes to `@feedback-duck/react-native`.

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

- `fields.videoAudio` (`boolean`, default `false`) on `FeedbackDuckFields` and `videoAudio?: boolean` on the Expo config plugin (adds only `NSMicrophoneUsageDescription` on iOS and `RECORD_AUDIO` on Android, without speech recognition). Private repos only; `publicRepo` forces `videoAudio` off. FeedbackDuck/sdk#25.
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

- `fields.video` with `FeedbackDuckVideoMode` (`'off'` or `'optional'`). Private repos only: it shows native H.264 screen video capture up to 30 s, with no audio track. `publicRepo` forces it off, the same as `email`, `screenshot`, and `voice`.
- `FeedbackDuckVideoMode` type export from the package root.

## 3.1.0 - 2026-12-06

### Added

- Initial Expo Module (`@feedback-duck/react-native`) for Expo SDK 58 and React Native 0.88.
- Bridges directly to native iOS (SwiftUI) and Android (Jetpack Compose) Feedback Duck UI using host-less `attachOverlay` and `detachOverlay`.
- Full TypeScript API (`configure`, `present`, `setBubbleEnabled`, `setShakeEnabled`, `getState`, `addStateListener`, `useFeedbackDuckState`).
- Support for all native config groups: `fields`, `types` (per-platform SF Symbol and Material icon names), `sounds`, `strings`, `theme`, and `publicRepo`.
- Expo config plugin (`app.plugin.js`) for iOS 17+, Android minSdk 26+, and optional voice permissions.
- Expo SDK 58 example app in `example/`.
