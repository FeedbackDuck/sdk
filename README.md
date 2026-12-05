# Feedback Duck SDK

In-app feedback for iOS and Android. Each report becomes a GitHub issue
through the Feedback Duck Worker. No third-party runtime dependency.
No analytics. Text only, with an optional screenshot.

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

Add the package by URL in Xcode. Use the package from version `1.0.0`.

```
https://github.com/FeedbackDuck/sdk
```

### Android (Gradle composite build)

Add the SDK as a git submodule and check out tag `v1.0.0`.

```bash
git submodule add https://github.com/FeedbackDuck/sdk feedback-duck-sdk
git -C feedback-duck-sdk checkout v1.0.0
```

Include the build in your `settings.gradle.kts`.

```kotlin
includeBuild("feedback-duck-sdk/android")
```

Add the dependency in your module `build.gradle.kts`.

```kotlin
dependencies {
    implementation("com.eslamx.feedbackduck:sdk:1.0.0")
}
```

Consumer requirements (from the SDK build files):

- Gradle 9.2.1 or later
- Android Gradle Plugin 9.0.1 or later (built-in Kotlin)
- Kotlin 2.2.10 or later (Compose compiler plugin)
- compileSdk 36 or later, minSdk 26
- JDK 21

Maven Central coordinates come later.

## Migrating from a vendored copy

The Gradle module is now `:sdk`. It was `:feedbackduck`.

- Change your dependency to `com.eslamx.feedbackduck:sdk:1.0.0`.
- Pass `endpoint` in `FeedbackDuckConfig`. The endpoint is now required.

## Configure

Pass your Worker URL. The SDK has no default endpoint.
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
    endpoint: URL(string: "https://feedback.example.com/v1/feedback")!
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
    endpoint = "https://feedback.example.com/v1/feedback",
)
FeedbackDuck.configure(context, config)
```

Wrap your root content.

```kotlin
FeedbackDuckHost {
    AppContent()
}
```

## Screenshots

The SDK can attach one screenshot to a report. The feature is on by default.
Set `screenshots = false` to turn it off.

When `screenshots` is `true`, add **Photos** (optional, user-initiated) to
your App Store privacy form and your Play Data safety form. State on your
privacy page that Feedback Duck stores attached screenshots in Cloudflare R2
for 180 days.

## Brand

The Feedback Duck mark shows in the floating bubble and in the form footer.
Set `branding = false` to hide only the footer line.

## License

MIT. Read `LICENSE`.
