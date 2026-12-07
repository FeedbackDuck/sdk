# Feedback Duck SDK

In-app feedback for iOS and Android. Each report becomes a GitHub issue
through the Feedback Duck Worker. No third-party runtime dependency.
No analytics. Text, optional screenshot, and optional voice note.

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

Add the package by URL in Xcode. Use the package from version `3.0.0`.

```
https://github.com/FeedbackDuck/sdk
```

### Android (Gradle composite build)

Add the SDK as a git submodule and check out tag `v3.0.0`.

```bash
git submodule add https://github.com/FeedbackDuck/sdk feedback-duck-sdk
git -C feedback-duck-sdk checkout v3.0.0
```

Include the build in your `settings.gradle.kts`.

```kotlin
includeBuild("feedback-duck-sdk/android")
```

Add the dependency in your module `build.gradle.kts`.

```kotlin
dependencies {
    implementation("com.eslamx.feedbackduck:sdk:3.0.0")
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
npx expo install https://github.com/FeedbackDuck/sdk/releases/download/v3.1.0/feedback-duck-react-native-3.1.0.tgz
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
      ref: v3.1.0
```

Read `flutter/README.md` for iOS 17, Android minSdk 26, and permission setup.

## Migrating from a vendored copy

The Gradle module is now `:sdk`. It was `:feedbackduck`.

- Change your dependency to `com.eslamx.feedbackduck:sdk:3.0.0`.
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
`voice` can be `off` (default) or `optional`.
The message is always required unless a voice note is attached. A required field blocks Preview until the
user fills it. On a public repo `email`, `screenshot`, and `voice` are always off.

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
        voice: .optional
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
    ),
)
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

## Screenshots, voice notes, and privacy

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

State on your privacy page that Feedback Duck stores attached screenshots and
voice notes in Cloudflare R2 for 180 days.

## Brand

The Feedback Duck mark shows in the floating bubble and in the form footer.
Set `branding = false` to hide only the footer line.

## License

MIT. Read `LICENSE`.
