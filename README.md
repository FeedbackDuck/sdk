# Feedback Duck SDK

In-app feedback for iOS and Android. Each report becomes a GitHub issue
through the Feedback Duck Worker. No third-party runtime dependency.
No analytics. Text, optional screenshot, optional voice note, and optional
screen video.

- API contract: `docs/API.md`
- Wire contract and shared test vectors: `contract/`
- Self-hosted Worker: <https://github.com/FeedbackDuck/worker>
- Website: <https://feedbackduck.eslamx.com>

## Requirements

- iOS 17 or later, Swift 6.
- Android minSdk 26, Jetpack Compose.

## Install with your AI agent

Paste this line into Claude Code, Codex, Cursor, or another coding agent:

```
Add Feedback Duck in-app feedback to this app. Fetch https://feedbackduck.eslamx.com/SKILL.md and follow it.
```

Or install the agent skill:

```bash
npx skills add FeedbackDuck/sdk
```

In Claude Code, you can also install it as a plugin:

```
/plugin marketplace add FeedbackDuck/sdk
/plugin install feedback-duck@feedback-duck
```

The skill lives in `skills/feedback-duck/SKILL.md`. The website copy is the master.
Run `./scripts/sync-skill.sh` before each release to update it.

## Install

### iOS (Swift Package Manager)

Add the package by URL in Xcode. Use the package from version `3.2.2`.

```
https://github.com/FeedbackDuck/sdk
```

### Android (Gradle composite build)

Add the SDK as a git submodule and check out tag `v3.2.2`.

```bash
git submodule add https://github.com/FeedbackDuck/sdk feedback-duck-sdk
git -C feedback-duck-sdk checkout v3.2.2
```

Include the build in your `settings.gradle.kts`.

```kotlin
includeBuild("feedback-duck-sdk/android")
```

Add the dependency in your module `build.gradle.kts`.

```kotlin
dependencies {
    implementation("com.eslamx.feedbackduck:sdk:3.2.2")
}
```

Consumer requirements (from the SDK build files):

- Gradle 9.2.1 or later
- Android Gradle Plugin 9.0.1 or later (built-in Kotlin)
- Kotlin 2.2.10 or later (Compose compiler plugin)
- compileSdk 36 or later, minSdk 26
- JDK 21

Maven Central coordinates come later.

### React Native and Expo

Install `@feedback-duck/react-native` from the release tarball (Expo SDK 58 / React Native 0.88, dev build required):

```bash
npx expo install https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
```

Read [react-native/README.md](react-native/README.md) for plugin setup, bare React Native steps, and usage.

### Flutter

Add `feedback_duck` from Git in `pubspec.yaml`:

```yaml
dependencies:
  feedback_duck:
    git:
      url: https://github.com/FeedbackDuck/sdk
      path: flutter
      ref: v3.2.2
```

Read `flutter/README.md` for iOS 17, Android minSdk 26, and permission setup.

## Migrating from a vendored copy

The Gradle module is now `:sdk`. It was `:feedbackduck`.

- Change your dependency to `com.eslamx.feedbackduck:sdk:3.2.2`.
- Pass your base Worker URL in `FeedbackDuckConfig.endpoint` (the SDK posts to `<endpoint>/v2/feedback`).

## Configure

Pass your base Worker URL (for example `https://feedback.example.com`). The SDK posts to `<endpoint>/v2/feedback` and has no default endpoint.
The URL must use `https` with a non-empty host. It must not have user info
or whitespace. An invalid endpoint never crashes your app. The SDK logs one
clear error and disables itself. Reconfigure with a valid endpoint to enable
it again.

### iOS

```swift
import FeedbackDuck

let config = FeedbackDuckConfig(
    appId: "my-app",
    appName: "My App",
    endpoint: URL(string: "https://feedback.example.com")!
)
FeedbackDuck.configure(config)
```

Add the bubble and shake triggers to your root view.

```swift
ContentView()
    .feedbackDuck()
```

### Android

```kotlin
val config = FeedbackDuckConfig(
    appId = "my-app",
    appName = "My App",
    endpoint = "https://feedback.example.com",
)
FeedbackDuck.configure(context, config)
```

Wrap your root content.

```kotlin
FeedbackDuckHost {
    AppContent()
}
```

### Host-less attach (Flutter, React Native, UIKit, Views)

Use the overlay attach API when your app has no SwiftUI root or Compose root.

**iOS (UIKit, Flutter, React Native):**

```swift
FeedbackDuck.attachOverlay()
// Later, to remove the overlay:
FeedbackDuck.detachOverlay()
```

The overlay attaches at `.normal + 1` on the foreground-active key window scene and waits if called before activation. Touches outside the bubble pass through without stealing keyboard focus, and shake events are observed on the host window without taking first responder.

**Android (Views, Flutter, React Native):**

```kotlin
FeedbackDuck.attachOverlay(activity)
// Later, to remove the overlay:
FeedbackDuck.detachOverlay(activity)
```

The overlay attaches to the activity decor view and works with `ComponentActivity`, `ReactActivity`, `FlutterFragmentActivity`, `FlutterActivity`, and plain `Activity`. Both calls are safe from any thread. Touches outside the bubble pass through and shake follows the activity lifecycle.

## Customize

The config has grouped options with the same names on iOS and Android:
`fields`, `types`, `sounds`, `strings`, and `theme`. There are no flat flags.

### Fields

`title`, `email`, and `screenshot` can be `off`, `optional`, or `required`.
`voice` and `video` can each be `off` (default) or `optional`.
`videoAudio` is a boolean (`false` by default) that opts into microphone
narration inside screen video.
The message is always required unless a voice note or a screen video is
attached. A required field blocks Preview until the user fills it. On a public
repo `email`, `screenshot`, `voice`, `video`, and `videoAudio` are always off.

```swift
let config = FeedbackDuckConfig(
    appId: "my-app",
    appName: "My App",
    endpoint: endpoint,
    fields: FeedbackDuckFields(
        title: .required,
        email: .off,
        screenshot: .optional,
        markup: true,
        voice: .optional,
        video: .optional
    )
)
```

```kotlin
val config = FeedbackDuckConfig(
    appId = "my-app",
    appName = "My App",
    endpoint = "https://feedback.example.com",
    fields = FeedbackDuckFields(
        title = FeedbackDuckFieldMode.Required,
        email = FeedbackDuckFieldMode.Off,
        screenshot = FeedbackDuckFieldMode.Optional,
        markup = true,
        voice = FeedbackDuckVoiceMode.Optional,
        video = FeedbackDuckVideoMode.Optional,
    ),
)
```

### Screen video

With `video = optional` on a private repo, the form shows **Record screen**,
and a long-press on the bubble starts a recording. The form hides while
recording and a stop pill shows the timer. Stop returns to the form with a
thumbnail, the duration, play, and delete.

- Up to 30 seconds, H.264 `.mp4`, 720 px short side, 1 Mbps. Video-only by
  default (`videoAudio: false`).
- Set `videoAudio: true` alongside `video: optional` on a private repo to mux
  device microphone audio (mono AAC-LC, 64 kbps) into the same `.mp4`. Host
  apps that enable `videoAudio` must declare `NSMicrophoneUsageDescription`
  (iOS) or `android.permission.RECORD_AUDIO` (Android) and Audio Data privacy
  labels. Leaving `videoAudio` off requires no microphone permission.
- If a host sets `videoAudio: true` without declaring the OS permission, or
  the user denies microphone access, the SDK records muted video instead of
  blocking the report.
- The clip stops and keeps on background, a call, screen lock, rotation, or
  three capture errors in a row. A clip under 1 second is dropped.
- Over 4 MiB: one re-encode at 700 kbps, then an offer to trim to the last
  20 seconds (preserving the audio track when present).
- Only the app windows are recorded. iOS uses the app-level ReplayKit capture
  and the Android compositor. The SDK bubble hides while recording. The iOS
  stop pill is a separate window. ReplayKit has no documented window
  exclusion, so check a device build if the pill must never appear.
- The video is kept for 90 days, like every other media type.
- Muted screen video needs no OS permission. ReplayKit consent is a system
  alert on the first recording (first-ever `videoAudio: true` recording on iOS
  chains the microphone permission alert and ReplayKit consent alert).

```swift
fields: FeedbackDuckFields(video: .optional, videoAudio: false)
```

```kotlin
fields = FeedbackDuckFields(video = FeedbackDuckVideoMode.Optional, videoAudio = false),
```

### Types

Pass an ordered list. Each entry sets `kind`, an optional `label`, and an
optional `icon`. The wire value stays `bug`, `idea`, or `other`. An empty
list uses the default Bug, Idea, Other list. One type hides the picker.

```swift
types: [
    FeedbackDuckTypeOption(kind: .bug, label: "Problem", icon: "exclamationmark.triangle"),
    FeedbackDuckTypeOption(kind: .idea, label: "Request"),
]
```

```kotlin
types = listOf(
    FeedbackDuckTypeOption(FeedbackDuckTypeKind.Bug, label = "Problem", icon = Icons.Default.Warning),
    FeedbackDuckTypeOption(FeedbackDuckTypeKind.Idea, label = "Request"),
),
```

### Sounds

Two CC0 quacks ship with the SDK. Quack A plays only when the user opens the
form with a bubble tap or a shake. A programmatic `present()` is silent. Quack
B plays after a successful send. iOS uses System Sound Services, which changes
no audio session and obeys the silent switch. Android plays only when the
ringer mode is normal. Pass `nil` or `null` to disable one sound. A custom file
never crashes the app.

```swift
sounds: FeedbackDuckSounds(
    enabled: true,
    open: .bundled,
    sent: .file(Bundle.main.url(forResource: "sent", withExtension: "caf")!)
)
```

```kotlin
sounds = FeedbackDuckSounds(
    enabled = true,
    open = FeedbackDuckSoundSource.Bundled,
    sent = FeedbackDuckSoundSource.Resource(R.raw.sent),
),
```

### Strings

One key set is used on both platforms. Lookup order is: the app `strings`
override map, the app localized resource with the same key, then the SDK
default.

```swift
strings: ["feedback.row.title": "Send a note to {app}"]
```

```kotlin
strings = mapOf("feedback.row.title" to "Send a note to {app}"),
```

Read every key in `docs/API.md`.

### Public repositories

Set `publicRepo` with the `owner/name` slug. The SDK shows a public warning.
The email field, screenshot row, and voice mic hide. The preview shows a "Post with my GitHub account" link
with the title, message, and a diagnostics table filled in. The link is
trimmed so the URL stays under 8000 bytes. The thanks page shows
"View on GitHub" when the Worker returns an `issueUrl`.

```swift
publicRepo: FeedbackDuckPublicRepo(slug: "my-org/my-app")
```

```kotlin
publicRepo = FeedbackDuckPublicRepo("my-org/my-app"),
```

## Screenshots, voice notes, videos, and privacy

The screenshot field is on by default. When it is not off, add **Photos**
(optional, user-initiated) to your App Store privacy form and your Play Data
safety form.

When `fields.voice` is `optional` on a private repo, iOS 26+ (`SpeechAnalyzer`)
and Android 13+ (on-device `SpeechRecognizer`) stream live text into the message
field. Older systems record audio only with no transcript. Audio leaves the
device only when the user turns on the attach toggle.

Add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to
iOS `Info.plist`, and declare `android.permission.RECORD_AUDIO` in your Android
app manifest (on Android, missing `RECORD_AUDIO` hides the mic button). Add
Apple **Audio Data** and Google Play **Voice or sound recordings** (optional,
user-initiated, app functionality, not linked, no tracking). On-device
transcription alone adds no store privacy label.

When `fields.video` is `optional`, add Apple **Photos or Videos** and Google
Play **Videos** (optional, user-initiated, app functionality, no tracking).
"No audio track" means the clip carries no microphone audio. "Not linked to
identity" is true only when the email field is empty.

State on your privacy page that Feedback Duck stores attached screenshots,
voice notes, and videos in Cloudflare R2 for 90 days.

## Brand

The Feedback Duck mark shows in the floating bubble and in the form footer.
Set `branding = false` to hide only the footer line.

## License

MIT. Read `LICENSE`.
