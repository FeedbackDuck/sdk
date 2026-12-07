---
name: feedback-duck
description: Add Feedback Duck in-app feedback to an iOS (SwiftUI) or Android (Jetpack Compose) app. Each user report becomes a GitHub issue through a self-hosted Cloudflare Worker. Use this skill when the user asks to add in-app feedback, bug reports, a feedback button, shake to report, or Feedback Duck to a mobile app, or to self-host the Feedback Duck Worker.
license: MIT
metadata:
  homepage: https://feedbackduck.eslamx.com/
  source: https://github.com/FeedbackDuck/sdk
---

# Feedback Duck integration

## Goal

Add Feedback Duck to this app. Users send a bug report, an idea, or other feedback from inside the app. A self-hosted Cloudflare Worker turns each report into a GitHub issue.

**Definition of done:** a test report from a debug build of this app becomes a GitHub issue in the target repository.

Feedback Duck has three parts:

1. The Worker (https://github.com/FeedbackDuck/worker). It runs in the user's own Cloudflare account.
2. A GitHub App. The Worker uses it to create issues.
3. The native SDK (https://github.com/FeedbackDuck/sdk) for iOS (SwiftUI) or Android (Jetpack Compose).

## Before you start

1. Do the "Detect" steps below. Read files only. Change nothing.
2. Show the user a numbered checklist of the changes you plan. Name each file, each command, and each step that the user must do.
3. Wait for one clear "yes". Do not change files or run write commands before that.

## Detect

### Platform

- **iOS, SwiftPM package:** `Package.swift` at the root, no app project.
- **iOS, XcodeGen:** `project.yml` next to a generated `.xcodeproj`. Edit `project.yml`, never the generated project.
- **iOS, Xcode project:** `.xcodeproj` without `project.yml`.
- **Android:** `settings.gradle.kts` and `app/build.gradle.kts` (Gradle Kotlin DSL). For Groovy DSL, convert the snippets to Groovy.
- **Both:** handle each app as a separate part. Each app gets its own `appId`.
- **Other platforms** (React Native, Flutter, web): STOP and tell the user that the SDK supports only native iOS and Android now. The Worker accepts any client that follows the contract.

### Existing integration

Search the code for `import FeedbackDuck`, `FeedbackDuck.configure`, `.feedbackDuck()`, `FeedbackDuckHost`, `com.eslamx.feedbackduck`, and `feedback-duck-sdk`.

- Add only the missing parts.
- Never replace or reconfigure a working setup.
- Keep the existing `appId` and endpoint.

### Worker endpoint

Ask the user: "Do you already have a deployed Feedback Duck Worker? If yes, send the base Worker URL (https://<your-domain>) and the appId for this app."

- **Yes:** check that the appId is in that Worker's `apps.json` (ask the user). Then skip Part A. Go to Part B or Part C.
- **No:** do Part A first.

## Rules

- **Do not pin versions from memory.** Find the latest SDK tag with `git ls-remote --tags https://github.com/FeedbackDuck/sdk`. Use that tag in place of `v3.0.0` (and the version without "v" in place of `3.0.0`) in the snippets below.
- **Never read or print secrets.** Do not open, print, or copy `.env`, `.dev.vars`, the `.pem` key file, or any token. Pipe the key file straight into `wrangler secret put`.
- **Never commit secrets.** Do not commit `.env`, `.dev.vars`, or any `.pem` file.
- **Keep the Worker fork private.** `apps.json` lists the user's repositories.
- **The endpoint is required.** Pass the base Worker URL (`https://<your-domain>`), not a full path. The SDK posts to `<endpoint>/v2/feedback`. It must be an `https` URL with a host, no user info, and no whitespace. A bad endpoint disables the SDK and logs one error.
- **Public repositories.** Set `publicRepo` with an `owner/name` slug. The SDK hides email, screenshot, and voice on the device and shows the public warning.
- **Ask before each human step.** When a step says "STOP and ask the user", stop, tell the user exactly what to do, and wait for "done".

## Part A: Self-host the Worker

Requirements: Bun, git, a Cloudflare account, and a domain on Cloudflare for the Worker (for example `feedback.example.com`).

### A1. Clone and install

Ask the user if they used the Deploy to Cloudflare button. If yes, clone their copy of the Worker in place of `FeedbackDuck/worker`, then run `bun install`. Otherwise run:

```bash
git clone https://github.com/FeedbackDuck/worker.git
cd worker
bun install
```

Keep the copy private. Ask the user for the GitHub owner, then run:

```bash
git remote rename origin upstream
gh repo create <owner>/feedback-duck-worker --private --source=. --remote=origin
```

### A2. Log in to Cloudflare

STOP and ask the user: run `bunx wrangler login` in their own terminal and approve it in the browser. Or the user sets `CLOUDFLARE_API_TOKEN` in their own shell. Never ask the user to paste a token into the chat. Check the result with `bunx wrangler whoami`.

### A3. Create the GitHub App

```bash
# Personal account
bun run setup:github-app

# GitHub organization
bun run setup:github-app --org your-org
```

The helper registers a private GitHub App with these permissions:

| Permission | Access |
| --- | --- |
| Issues | Read and write |
| Metadata | Read-only |
| Webhooks | Disabled |

- STOP and ask the user: confirm the App creation in the browser window that the helper opens.
- STOP and ask the user: install the new App on each target repository (GitHub > Settings > Developer settings > GitHub Apps > the App > Install App).

The helper writes `.github-app.pkcs8.pem` with mode `0600` and prints the App ID. Do not open the `.pem` file.

### A4. Configure apps.json

Run `cp apps.example.json apps.json`. Then add one entry for each app:

```json
{
  "my-app-ios": {
    "repo": "your-org/my-app-ios",
    "enabled": true,
    "origins": []
  },
  "my-app-web": {
    "repo": "your-org/my-app-web",
    "enabled": true,
    "origins": ["https://app.example.com"]
  }
}
```

- `appId` (the key) is public. Use lowercase letters, digits, and hyphens, up to 64 characters.
- `repo` is the GitHub repository that gets the issues.
- Native apps send no Origin header. Keep `origins` empty for them.
- `apps.json` is gitignored. Commit it with `git add -f apps.json` only in the private fork.

### A5. Set the custom domain

Ask the user for the domain. Add the route and set `MEDIA_BASE_URL` (origin only) in `wrangler.jsonc`:

```jsonc
{
  "vars": {
    "MEDIA_BASE_URL": "https://feedback.example.com"
  },
  "routes": [
    { "pattern": "feedback.example.com", "custom_domain": true }
  ]
}
```

Keep `workers_dev` and `preview_urls` false.

### A6. Create the R2 bucket

The Deploy to Cloudflare button creates the bucket. For a manual clone, create it and add the 180-day expiry rule for `shots/` and `voice/` (or the whole bucket). Check the flags with `bunx wrangler r2 bucket lifecycle add --help` first.

```bash
bunx wrangler r2 bucket create feedback-duck-screenshots
bunx wrangler r2 bucket lifecycle add feedback-duck-screenshots expire-shots shots/ --expire-days 180
bunx wrangler r2 bucket lifecycle add feedback-duck-screenshots expire-voice voice/ --expire-days 180
```

### A7. Set secrets, verify, and deploy

STOP and ask the user: save the key file `.github-app.pkcs8.pem` in a password manager. Do not read the file yourself. Wait for "done".

Then run this. Replace `<app-id>` with the App ID that the helper printed. The App ID is not a secret.

```bash
echo <app-id> | bunx wrangler secret put GITHUB_APP_ID
bunx wrangler secret put GITHUB_APP_PRIVATE_KEY < .github-app.pkcs8.pem
./scripts/verify.sh && bunx wrangler deploy
```

STOP and ask the user: confirm that the key is in the password manager. Then delete the key file with `rm .github-app.pkcs8.pem`.

### A8. Smoke test

```bash
ENDPOINT=https://<your-domain>/v2/feedback APP_ID=<app-id> ./scripts/smoke.sh
```

Expect `status: 201` and `smoke passed`. A new issue appears in the target repository.

### A9. Commit the Worker config

Commit `wrangler.jsonc` and `apps.json` (with `git add -f apps.json`) to the private fork and push. Never commit the `.pem` file.

## Part B: iOS SDK

Requirements: iOS 17 or later, Swift 6.

### B1. Install the package

Package URL: `https://github.com/FeedbackDuck/sdk`. Product: `FeedbackDuck`. Use the latest tag from the Rules section.

- **XcodeGen:** add the package to `project.yml` and the app target, then run `xcodegen generate`:

```yaml
packages:
  FeedbackDuck:
    url: https://github.com/FeedbackDuck/sdk
    from: <latest-version>

targets:
  YourApp:
    dependencies:
      - package: FeedbackDuck
```

- **SwiftPM package:** add `.package(url: "https://github.com/FeedbackDuck/sdk", from: "<latest-version>")` and `.product(name: "FeedbackDuck", package: "sdk")` to the target.
- **Xcode project:** STOP and ask the user: in Xcode, choose File > Add Package Dependencies, paste the package URL, and add `FeedbackDuck` to the app target. Do not edit `project.pbxproj` by hand.

### B2. Configure and attach

Call `FeedbackDuck.configure` once at launch, for example in the `App` initializer. Add `.feedbackDuck()` to the root view. The modifier installs the floating bubble, the shake trigger, and the presenter.

```swift
// SwiftPM: https://github.com/FeedbackDuck/sdk (v3.0.0)
import FeedbackDuck

let config = FeedbackDuckConfig(
  appId: "my-app-ios",
  appName: "My App",
  endpoint: URL(string: "https://feedback.example.com")!,
  publicRepo: FeedbackDuckPublicRepo(slug: "my-org/my-app"),
  fields: FeedbackDuckFields(
    title: .required,
    email: .off,
    screenshot: .off,
    markup: false,
    voice: .off
  ),
  types: [
    FeedbackDuckTypeOption(kind: .bug, label: "Problem", icon: "exclamationmark.triangle"),
    FeedbackDuckTypeOption(kind: .idea, label: "Request"),
  ],
  sounds: FeedbackDuckSounds(enabled: true, open: .bundled, sent: .bundled),
  strings: ["feedback.row.title": "Send a note to {app}"]
)
FeedbackDuck.configure(config)

ContentView().feedbackDuck()
```

Optional: add a "Send feedback" row in Settings that calls `FeedbackDuck.present()`. If you set `fields.voice` to `.optional` on a private repo, add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to `Info.plist`.

## Part C: Android SDK

Requirements: minSdk 26, compileSdk 36 or later, JDK 21, Gradle 9.2.1 or later, AGP 9.0.1 or later, Kotlin 2.2.10 or later, and Jetpack Compose.

### C1. Add the SDK as a submodule

Use the latest tag from the Rules section:

```bash
git submodule add https://github.com/FeedbackDuck/sdk feedback-duck-sdk
git -C feedback-duck-sdk checkout v3.0.0
```

CI checkouts must fetch submodules (for GitHub Actions: `submodules: recursive` in `actions/checkout`).

### C2. Add the Gradle composite build

```kotlin
// settings.gradle.kts
includeBuild("feedback-duck-sdk/android")

// app/build.gradle.kts
dependencies {
    implementation("com.eslamx.feedbackduck:sdk:3.0.0")
}
```

### C3. Configure and attach

Call `FeedbackDuck.configure` in `Application.onCreate`. If the app has no `Application` class, create one and set `android:name` in `AndroidManifest.xml`. Wrap the root content in `FeedbackDuckHost`:

```kotlin
// settings.gradle.kts: includeBuild("feedback-duck-sdk/android")
// dependency: implementation("com.eslamx.feedbackduck:sdk:3.0.0")
val config = FeedbackDuckConfig(
  appId = "my-app-android",
  appName = "My App",
  endpoint = "https://feedback.example.com",
  publicRepo = FeedbackDuckPublicRepo("my-org/my-app"),
  fields = FeedbackDuckFields(
    title = FeedbackDuckFieldMode.Required,
    email = FeedbackDuckFieldMode.Off,
    screenshot = FeedbackDuckFieldMode.Off,
    markup = false,
    voice = FeedbackDuckVoiceMode.Off,
  ),
  types = listOf(
    FeedbackDuckTypeOption(FeedbackDuckTypeKind.Bug, label = "Problem", icon = Icons.Default.Warning),
    FeedbackDuckTypeOption(FeedbackDuckTypeKind.Idea, label = "Request"),
  ),
  sounds = FeedbackDuckSounds(
    enabled = true,
    open = FeedbackDuckSoundSource.Bundled,
    sent = FeedbackDuckSoundSource.Bundled,
  ),
  strings = mapOf("feedback.row.title" to "Send a note to {app}"),
)
FeedbackDuck.configure(context, config)

FeedbackDuckHost { AppContent() }
```

Call `enableEdgeToEdge()` in the host Activity `onCreate` before `setContent`. The floating bubble needs it to track the keyboard.

Optional: add a "Send feedback" row in Settings that calls `FeedbackDuck.present(context)`. If you set `fields.voice` to `FeedbackDuckVoiceMode.Optional` on a private repo, declare `android.permission.RECORD_AUDIO` in `AndroidManifest.xml`.

### SDK options

The config uses grouped options: `fields`, `types`, `sounds`, `strings`, and `publicRepo`. There are no flat flags. Read every string key in https://github.com/FeedbackDuck/sdk/blob/v3.0.0/docs/API.md.

| Field | Type | Default | Notes |
| --- | --- | --- | --- |
| `appId` | String | `required` | Allowlist key in apps.json. Matches ^[a-z0-9-]+$ up to 64 characters. |
| `appName` | String | `required` | Host app label displayed in form copy and retry messages. |
| `endpoint` | URL / String | `required` | Base Worker URL (for example https://feedback.example.com). SDK posts to /v2/feedback. Must use https with a host, no user info, and no whitespace. |
| `publicRepo` | FeedbackDuckPublicRepo? | `nil` | An owner/name slug for a public repository. Hides email, screenshot, and voice, shows the public warning, and offers the GitHub link. |
| `fields` | FeedbackDuckFields | `.default` | Sets title, email, and screenshot to off, optional, or required. Sets markup (bool) and voice (off default, or optional). |
| `types` | [FeedbackDuckTypeOption] / List | `Bug, Idea, Other` | Ordered picker list. Set kind, label, and icon. Wire values stay bug, idea, and other. |
| `sounds` | FeedbackDuckSounds | `on, bundled` | Sets enabled, open, and sent. Quack A plays on a bubble tap or a shake only. Quack B plays after a send. The silent switch and ringer mode apply. |
| `strings` | Map | `empty` | Override map for any dotted key. Lookup: app map, app resource, then SDK default. |
| `bubble` | FeedbackDuckTrigger | `.beta` | Controls the floating button trigger: off, beta (ON in TestFlight/debug), or on. |
| `shake` | FeedbackDuckTrigger | `.beta` | Controls the shake trigger: off, beta, or on. |
| `bubbleBottomInset` | CGFloat / Dp | `100` | Keeps the snapped floating bubble above bottom host app controls. |
| `branding` | Bool | `true` | Controls only the 'Sent with Feedback Duck' footer line inside the form. |
| `previewPlacement` | FeedbackDuckPreviewPlacement | `.inline` | Puts the Preview button at the end of the form (inline) or in the top bar, opposite Close (topBar). Nothing stays above the keyboard. |
| `theme` | FeedbackDuckTheme | `.default` | Custom light and dark color tokens, card radii, and font overrides. |

## Verify

1. Build the app. Use the project's own build or verify script if it has one.
2. Run the Worker smoke test (step A8) against the endpoint.
3. Run a debug build. Call `FeedbackDuck.present()` (iOS) or `FeedbackDuck.present(context)` (Android), or tap the floating bubble. Send a test report.
4. Confirm that the GitHub issue appears. Use `gh issue list --repo <owner>/<repo> --limit 3`, or ask the user to check.

## Store compliance (human)

Tell the user to do these steps. You cannot do them.

- When `fields.screenshot` is not `off` (the default is `optional`), add **Photos** (optional, user-initiated) to the App Store privacy form and to the Google Play Data safety form.
- When `fields.voice` is `optional` (the default is `off`) on a private repo, add Apple **Audio Data** and Google Play **Voice or sound recordings** (optional, user-initiated, app functionality, not linked, no tracking). On-device transcription alone adds no store privacy label.
- State on the app privacy page that Feedback Duck stores attached screenshots and voice notes in Cloudflare R2 for 180 days (private repos only, when the user turns on the attach toggle).

## Fallback links

- Docs: https://feedbackduck.eslamx.com/docs/ (Markdown: https://feedbackduck.eslamx.com/docs.md)
- Index for agents: https://feedbackduck.eslamx.com/llms.txt
- Full text for agents: https://feedbackduck.eslamx.com/llms-full.txt
- Contract schema: https://feedbackduck.eslamx.com/contract/feedback.v2.schema.json

## Report

End with this summary. Fill every line.

```text
Feedback Duck: <done | blocked>
Platform: <iOS | Android | both>
Endpoint: https://<your-domain>
appId: <app-id>
Target repository: <owner>/<repo>
Changed files:
- <path>
Human steps left:
- <step or "none">
Next step: <one action>
```
