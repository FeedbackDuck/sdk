# Feedback Duck for Flutter

Flutter plugin for the Feedback Duck SDK. Calls bridge directly to the native iOS (SwiftUI) and Android (Jetpack Compose) UI.

## Requirements

- Flutter `3.44.0` or later, Dart `3.8.0` or later.
- iOS deployment target `17.0` or later (SwiftPM or CocoaPods).
- Android `minSdk 26`, `compileSdk 36`, AGP 9+ with built-in Kotlin, JDK 17+.

## Install

Add `feedback_duck` from Git in your app `pubspec.yaml`:

```yaml
dependencies:
  feedback_duck:
    git:
      url: https://github.com/FeedbackDuck/sdk
      path: flutter
      ref: v3.2.1
```

Run `flutter pub get`.

## Platform setup

### iOS

Set the iOS deployment target to `17.0` in `ios/Runner.xcodeproj` (and `ios/Podfile` if you disable SwiftPM).

When `fields.voice` is `FeedbackDuckVoiceMode.optional`, add these keys to `ios/Runner/Info.plist`:

```xml
<key>NSMicrophoneUsageDescription</key>
<string>Record an optional voice note for your feedback report.</string>
<key>NSSpeechRecognitionUsageDescription</key>
<string>Transcribe your voice note on this device into the feedback message.</string>
```

### Android

The plugin merges `INTERNET`, speech service `<queries>`, and `FeedbackDuckActivity` into your app manifest automatically.

Set `minSdk = 26` and `compileSdk = 36` in `android/app/build.gradle.kts`.

When `fields.voice` is `FeedbackDuckVoiceMode.optional`, add `RECORD_AUDIO` to `android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.RECORD_AUDIO" />
```

Without `RECORD_AUDIO`, the Android form hides the mic button.

## Screen video

Set `fields.video` to `FeedbackDuckVideoMode.optional` to show "Record screen" in the form and on a long-press of the bubble. Video is a native H.264 screen capture, up to 30 s, with no audio track. The screen recorder runs in the native SDK, not in Dart.

```dart
await FeedbackDuck.configure(
  const FeedbackDuckConfig(
    appId: 'my-app',
    appName: 'My App',
    endpoint: 'https://feedback.example.com',
    fields: FeedbackDuckFields(video: FeedbackDuckVideoMode.optional),
  ),
);
```

- Default is `FeedbackDuckVideoMode.off`.
- Private repos only. A non-nil `publicRepo` forces video off, the same as email, screenshot, and voice.
- iOS hides "Record screen" when ReplayKit reports the recorder is not available (simulator, AirPlay, another recorder).

## Configure and use

Call `FeedbackDuck.configure` once at startup. It attaches the floating bubble and shake overlay by default (`attachOverlay: true`).

```dart
import 'package:feedback_duck/feedback_duck.dart';

await FeedbackDuck.configure(
  const FeedbackDuckConfig(
    appId: 'my-app',
    appName: 'My App',
    endpoint: 'https://feedback.example.com',
  ),
);
```

Open the native feedback form from any button:

```dart
await FeedbackDuck.present();
```

Observe state and toggle triggers:

```dart
FeedbackDuck.state.value.bubbleEnabled;
await FeedbackDuck.setBubbleEnabled(true);
await FeedbackDuck.setShakeEnabled(false);
```

Use `FeedbackDuck.state` with `ValueListenableBuilder`, or listen to `FeedbackDuck.stateStream`.

## Customize

Pass grouped options on `FeedbackDuckConfig`:

- `fields`: `title`, `email`, `screenshot` (`off`, `optional`, `required`), `markup`, `voice` (`off`, `optional`), and `video` (`off`, `optional`).
- `types`: list of `FeedbackDuckTypeOption` with `kind`, `label`, and `FeedbackDuckTypeIcon(ios: ..., android: ...)`.
- `sounds`: `enabled`, `open`, and `sent` (`FeedbackDuckSoundSource.bundled()`, `FeedbackDuckSoundSource.asset('...')`, or `null`).
- `strings`: map of dotted keys to override SDK copy.
- `theme`: `light` and `dark` `FeedbackDuckPalette`, radii, and font families.
- `publicRepo`: `FeedbackDuckPublicRepo('owner/name')` for public repositories.

An invalid `endpoint` logs an error and disables the SDK without crashing.

## License

MIT. Read `LICENSE`.
