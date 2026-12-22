# Feedback Duck SDK — API Contract (iOS + Android)

- **Version:** 3.3.0
- **Status:** Locked before parallel work (`qa.parity-contract-before-parallel-workers`)
- **Wire and behavior rules:** contract v2 (`contract/feedback.v2.schema.json`). This file adds the public API, the UI, and the triggers.
- **Shared test vectors:** `contract/vectors.json`. Both platforms load this file in unit tests. A vector that fails on one platform is a parity bug.

Both platforms use the same names. Swift uses `camelCase` cases. Kotlin uses `sealed`/`enum` with the same names.

## 1. Public API

| Concept | iOS (Swift 6, iOS 17+, SwiftUI) | Android (Kotlin, minSdk 26, Compose) |
| :--- | :--- | :--- |
| Configure once at launch | `FeedbackDuck.configure(_ config: FeedbackDuckConfig)` | `FeedbackDuck.configure(context: Context, config: FeedbackDuckConfig)` in `Application.onCreate` |
| Open the form | `FeedbackDuck.present()` | `FeedbackDuck.present(context: Context)` |
| Install bubble + shake + presenter | `View.feedbackDuck()` on the root view | `FeedbackDuckHost { content }` around the root content |
| Host-less bubble + shake overlay | `FeedbackDuck.attachOverlay()` / `detachOverlay()` | `FeedbackDuck.attachOverlay(activity)` / `detachOverlay(activity)` |
| User preferences and draft state | `FeedbackDuck.state` (`@MainActor @Observable FeedbackDuckState`) | `FeedbackDuck.state` (`StateFlow<FeedbackDuckState>`) + setters on `FeedbackDuck` |

`FeedbackDuckState` fields: `bubbleEnabled: Bool`, `shakeEnabled: Bool`, `hasWaitingDraft: Bool`, `isPresented: Bool`.
Setters: `setBubbleEnabled(Bool)`, `setShakeEnabled(Bool)`. Each setter persists the user choice.

`configure` also runs the launch auto-retry: when the stored draft was last `retry`, send it once in the background. Never block launch.

`present()` before `configure` is a programmer error: `assertionFailure` (iOS) / `check` (Android) in debug, no-op in release.

### 1.1 Host-less attach (Flutter, React Native, UIKit, Views)

Use these methods when the host app has no SwiftUI root or Compose root.

Use one host path only: either the root modifier (iOS `.feedbackDuck()`, Android `FeedbackDuckHost`) or `attachOverlay`. Both together render two bubbles. The Flutter and React Native wrappers use `attachOverlay`, so do not add the root modifier in those apps.

- **iOS:** Call `@MainActor FeedbackDuck.attachOverlay()` once at launch or when a scene activates. Call `FeedbackDuck.detachOverlay()` to remove it.
  - The SDK adds a passthrough `UIWindow` at `.normal + 1` on the foreground-active key window scene. This level stays above Flutter, React Native, and UIKit app windows while host `UIAlertController` alerts and system alerts stay above the bubble. The bubble does not cover in-window modal sheets.
  - The overlay follows one foreground-active key window scene at a time (single-scene assumption). Multi-window apps do not get duplicate bubbles across scenes.
  - Touches outside the bubble reach the app window. The overlay window never becomes key and never steals keyboard focus.
  - If called early, the overlay attaches when a scene activates. Calling attach twice does nothing.
  - On first `attachOverlay()`, the SDK exchanges `UIWindow.motionEnded(_:with:)` once on `UIWindow` (idempotent, always calls the original implementation). It also attaches `ShakeDetectorViewController` to the host root controller without stealing first responder, and reattaches when the host window or root controller changes. Shake ignores events while the keyboard is visible.
  - A host responder that overrides `motionEnded(_:with:)` and does not call `super` stops the event before it reaches the window. Then shake does not open the form.
  - Resources: SwiftPM builds use `Bundle.module`. CocoaPods builds (Flutter fallback, React Native) must ship the strings and sounds in a resource bundle named `FeedbackDuckResources` or `feedback_duck_resources`. Any other name makes the SDK fall back to English strings and no bundled sounds.
- **Android:** Call `FeedbackDuck.attachOverlay(activity: Activity)` and `FeedbackDuck.detachOverlay(activity: Activity)` from any thread.
  - The SDK adds a passthrough `ComposeView` container to the activity decor view and ties shake detection to the activity lifecycle.
  - On plain `Activity` or `FlutterActivity` hosts without decor `ViewTree` owners, the SDK installs fallback lifecycle and saved-state owners on the overlay.
  - Touches outside the bubble pass through to underlying views. Calling attach twice for the same activity does nothing.
  - Screenshot capture hides the overlay bubble for two frames before `PixelCopy` runs.

## 2. Config

| Field | Type | Default | Notes |
| :--- | :--- | :--- | :--- |
| `appId` | String | required | Must match `^[a-z0-9-]+$`, max 64 |
| `appName` | String | required | Shown in copy, for example "Only the Demo team sees this." |
| `endpoint` | URL / String | required | Base Worker URL from the host app. The SDK posts to `<endpoint>/v2/feedback`. Must use `https`, with a non-empty host, no user info, and no whitespace. |
| `publicRepo` | `FeedbackDuckPublicRepo?` | `nil` | `{ slug: "owner/name" }`. A non-nil value means a public repo and enables the own-account link. |
| `fields` | `FeedbackDuckFields` | `.default` | Section 2.1 |
| `types` | `[FeedbackDuckTypeOption]` | Bug, Idea, Other | Section 2.2 |
| `sounds` | `FeedbackDuckSounds` | on, bundled | Section 2.3 |
| `strings` | `[String: String]` / `Map<String, String>` | empty | Override map. Section 2.4 |
| `bubble` | `FeedbackDuckTrigger` | `.beta` | Default for the user toggle |
| `shake` | `FeedbackDuckTrigger` | `.beta` | Default for the user toggle |
| `bubbleBottomInset` | points / dp | `100` | The bubble never enters this band at the bottom (host bottom buttons) |
| `branding` | Bool | `true` | Hides only the form footer line |
| `previewPlacement` | `FeedbackDuckPreviewPlacement` | `.inline` | `.inline` puts Preview at the end of the form, scrolling with it. `.topBar` puts Preview in the top bar, opposite Close. Nothing is pinned above the keyboard in either mode. |
| `theme` | `FeedbackDuckTheme` | `.default` | Section 4 |

An invalid endpoint never crashes the host app. The SDK logs one clear error
and disables itself. No bubble, shake, send, or draft retry runs. Reconfigure
with a valid endpoint to enable it again.

`FeedbackDuckTrigger`: `off` (forced off, toggle has no effect, state reads `false`), `beta` (user toggle, default ON in beta builds, OFF otherwise), `on` (user toggle, default ON).
Beta build: iOS `AppTransaction.shared` verified with `environment` `.sandbox` (TestFlight) or `.xcode`, or a `DEBUG` build. Android `ApplicationInfo.FLAG_DEBUGGABLE`. Error or unknown: not beta. The user choice, once set, always wins over the default.

Test Lab devices (Android): Google Play pre-launch reports run on Firebase Test Lab, and the robot crawler taps any button it finds. When `Settings.System` `firebase.test.lab` is `"true"`, the SDK turns the bubble and shake off, ignores the setters, ignores `present()`, and never starts a screen recording. No report leaves a Test Lab device. iOS has no such robot.

### 2.1 Fields

`FeedbackDuckFields` has `title`, `email`, `screenshot`, `markup`, `voice`, `video`, and `videoAudio`.
`title`, `email`, and `screenshot` use `FeedbackDuckFieldMode`: `off`,
`optional`, or `required`. `voice` uses `FeedbackDuckVoiceMode`: `off` or
`optional`. `video` uses `FeedbackDuckVideoMode`: `off` or `optional`.
`videoAudio` is a `Bool` / `Boolean` that defaults to `false`.
The defaults are `optional`, `markup: true`, `voice: off`, `video: off`, and `videoAudio: false`.
`message` is required unless a voice note or a screen video is attached.
Android form rule: a screen video shorter than 5 seconds needs a message or a voice note. The form keeps Preview off and shows `feedback.form.video.notice.needs_text`. Store test robots send such clips. The wire contract does not change.

- `off` hides the field and omits its value from the report.
- `optional` shows the field and allows an empty value.
- `required` shows the field and blocks Preview until the user fills it. The
  SDK shows `feedback.form.error.required` when the user tries to continue.
- A required screenshot blocks Preview until the user turns the attach switch
  on. If no capture exists, the check does nothing.
- `videoAudio: true` records device microphone narration inside the screen video
  when `video` is `optional` and the repo is private. Host apps that enable it
  must declare `NSMicrophoneUsageDescription` (iOS) or `RECORD_AUDIO` (Android).
  When `videoAudio` is `false` (default), the SDK never requests microphone
  permission for screen video.
- A public repo forces `email`, `screenshot`, `voice`, and `video` to `off`,
  and `markup` and `videoAudio` to `false`.


### 2.2 Types

`FeedbackDuckTypeOption` has `kind`, optional `label`, and optional `icon`.
`kind` is `bug`, `idea`, or `other`. The list order is the picker order. An
omitted kind is hidden. With one type the SDK hides the picker. An empty list
is invalid. The SDK uses the default Bug, Idea, Other list and logs once.

The wire contract does not change. The request still sends `type: bug`, `type:
idea`, or `type: other`.

Icons: an SF Symbol name on iOS, an `ImageVector` on Android.

### 2.3 Sounds

`FeedbackDuckSounds` has `enabled`, `open`, and `sent`. The defaults are on and
bundled. Quack A (`open`) plays when the form opens. Quack B (`sent`) plays
after a successful send. A nil source disables that one sound. A file or
resource that fails to load never crashes the app.

- Quack A plays only when the user opens the form: a bubble tap or a shake.
  A programmatic `present()` is silent.
- A quack plays only after the UI starts. A failed presentation is silent.
- iOS uses System Sound Services. It changes no audio session, mixes with other
  audio, and obeys the silent switch.
- Android plays only when the ringer mode is `RINGER_MODE_NORMAL`. It uses a
  `SoundPool` with `USAGE_ASSISTANCE_SONIFICATION`, loads in the background,
  and releases on teardown.
- Sources: iOS `.bundled` or `.file(URL)`. Android `Bundled`,
  `Resource(resId)`, or `UriSource(uri)`.
- Sources and licenses: `sounds/LICENSES.md`.

### 2.4 Strings

One dotted key set is used on both platforms. Lookup order:

1. The app `strings` override map.
2. The app localized resource with the same key. iOS reads `Bundle.main`
   `Localizable`. Android reads the merged app resource with the same name.
3. The SDK default.

Android maps dots to underscores (`feedback_row_title`). The SDK prefixes no
key. `{app}` becomes `appName`.

### 2.5 Public repositories

A public repo is `publicRepo != nil`.

- The Form hides the email field and the voice mic button.
- The Preview shows `feedback.preview.public`: "This will be posted publicly
  on GitHub. Do not include private data."
- The report strips `email`, `screenshot`, `audio`, and `dictated`, per contract v2.

The slug must match `owner/name`, with ASCII letters, digits, `.`, `_`, or `-`
in each part and no `.` or `..` part. An invalid slug shows no own-account link.

When a slug is valid, the Preview also shows a secondary link
`feedback.preview.github_link`. It opens
`https://github.com/<slug>/issues/new` in the browser with the title, message,
and diagnostics table prefilled. The link notes that the screenshot is not
included (`feedback.preview.github_note`).

Title rule, same as the Worker: use `title` when it is not blank. Else use
`<Type label>: <first line of message, max 80 code points>`.

The SDK trims the body so the full URL stays under 8000 bytes. It keeps the
diagnostics table and cuts the message from the end.

The Result page shows `feedback.result.view_on_github` only when a delivered
response contains a trusted `issueUrl`: scheme `https` and host exactly
`github.com` (case-insensitive). Any other URL is hidden.

### 2.6 Shared prefilled URL vectors

`contract/vectors.json` has a `prefilledIssue` list. Both platforms load it.
The list checks the title rule, the body prefix, percent encoding, and the
8000-byte trim.

## 3. Screens (full pages, no sheets for input)

Presentation:
- iOS: a `UIHostingController` presented with `.fullScreen` from the top-most view controller of the key window scene (so it works over host sheets and without the modifier). It holds its own `NavigationStack`. Form → Preview (push) → Result (replaces the stack, no back).
- Android: `FeedbackDuckActivity` (theme `Theme.FeedbackDuck`, edge to edge) with an internal Compose nav state. System back goes Preview → Form → close.

| Page | Content | Primary button | Other |
| :--- | :--- | :--- | :--- |
| Form | Back/close icon top start. Title "Send feedback". Lead. Waiting-draft panel (only when a draft exists). Segmented Bug / Idea / Other. Title (optional). What happened? (multiline, optional voice mic). Optional "Record screen" button. Video row (thumbnail, duration, play, delete, retention note). Email (optional) unless `publicRepo`. Optional screenshot row. Inline validation hint under the failing field | Preview (disabled until message is filled, or a voice note or video is attached) | |
| Preview | Title "Preview". Lead. Panel 1: type label (small caps), title, message, email. Voice panel when a note is attached. Video panel when a clip is attached (thumbnail, duration, play, delete, retention note). Panel 2 "Also sent": Phone system, App version (`appVersion (build)`), Language. Note line (private) or public warning (`publicRepo`). Public repos with a slug also show the own-account GitHub link. | Send (shows progress, disabled while sending) | Back |
| Result | Icon in an inset square, title, body. One per result kind (section 5) | Done (closes) | Secondary per section 5 |

Waiting-draft panel: "One note is waiting", the draft title or the first 40 code points of its message in quotes, then "Not sent yet." Buttons Send now (primary) and Discard (secondary). Send now opens Result with the new result. Discard clears the draft after no confirmation (it is the user's own text and the panel already shows it).

When the user taps Send, store the draft first, then send. Clear it only on `delivered` with the matching `reportId`.

Bubble:
- 52 pt/dp circle, `accent` fill, `onAccent` Feedback Duck mark (section 9.13), 1 px `line` border, no shadow.
- Starts at the trailing edge, 55 % of the height. Drag moves it. On release it snaps to the nearest side edge with an 12 pt/dp margin and clamps between the top safe area + 12 and the bottom safe area + `bubbleBottomInset`.
- Persist the last snapped position (edge + vertical fraction).
- Hidden while the keyboard is visible, while the feedback UI is presented, and when `bubbleEnabled` is false.
- Accessibility: label "Send feedback", button trait/role, test ID `feedback.bubble`. Minimum target 48.

Shake: iOS `.feedbackDuck()` uses a swizzle-free `UIViewControllerRepresentable` (`ShakeDetectorViewController`). Host-less `attachOverlay()` exchanges `UIWindow.motionEnded(_:with:)` once on the first attach (always calls the original method) and ignores shakes while the keyboard is visible. Android uses `SensorManager` accelerometer (2.7 g threshold, 2 peaks within 1 s, 1.5 s debounce) registered only while the host is resumed and configured. Shake while presented does nothing.

## 4. Theme

`FeedbackDuckTheme` holds light and dark palettes plus type and shape. Dark/light follows the host (iOS `colorScheme`, Android `isSystemInDarkTheme()` unless the host passes `darkTheme: Boolean` to `FeedbackDuckHost`; the Activity reads `AppCompatDelegate`-free `uiMode`).

| Token | Default light | Default dark |
| :--- | :--- | :--- |
| `background` | `#FFFFFF` | `#14171C` |
| `surface` | `#FFFFFF` | `#1E222A` |
| `inset` | `#F4F5F7` | `#1A1E25` |
| `ink` | `#22272F` | `#F4F4F2` |
| `muted` | `#5F6877` | `#A9B0BC` |
| `line` | `#E1E4E8` | `#2E343E` |
| `accent` | `#495464` | `#E8E8E8` |
| `onAccent` | `#FFFFFF` | `#14171C` |
| `danger` | `#B3261E` | `#F2B8B5` |

Shape: `cardRadius` 14, `controlRadius` 12. Button height 54. Type: `titleFont` (default system bold 30), `bodyFont` (default system 16). iOS takes `Font` values. Android takes `FontFamily` values. No shadows. No pills. Status in plain text.

## 5. Strings and Result Pages

Strings live in the SDK (String Catalog `Localizable.xcstrings` in the SDK resource bundle on iOS, `res/values/strings.xml` on Android). `{app}` is `appName`. Android names: dots → underscores, `feedback_duck_` prefix is NOT used, follow the contract (`feedback_row_title`). A host overrides any string on both platforms through
`FeedbackDuckConfig.strings` keyed by the dotted key. The app can also add a
same-name localized resource that wins over the SDK default. Android maps dots
to underscores.

| Key | English |
| :--- | :--- |
| `feedback.row.title` | Send feedback |
| `feedback.row.detail` | Report a problem or share an idea |
| `feedback.form.lead` | Tell us what went wrong or what would help. We read every note. |
| `feedback.type.bug` / `.idea` / `.other` | Bug / Idea / Other |
| `feedback.form.title` | Title (optional) |
| `feedback.form.title_required` | Title |
| `feedback.form.title.placeholder` | A few words |
| `feedback.form.message` | What happened? |
| `feedback.form.message.placeholder` | Tell us in your own words |
| `feedback.form.email` | Email (optional) |
| `feedback.form.email_required` | Email |
| `feedback.form.email.placeholder` | For a reply |
| `feedback.form.voice.mic` | Record voice note |
| `feedback.form.voice.stop` | Stop recording |
| `feedback.form.voice.permission_denied` | Microphone access is off. You can still type your note. |
| `feedback.form.voice.attach` | Attach my voice note |
| `feedback.form.voice.title` | Voice note |
| `feedback.form.voice.delete` | Delete |
| `feedback.video.record` | Record screen |
| `feedback.video.stop` | Stop recording |
| `feedback.video.recording` | Recording the screen |
| `feedback.video.title` | Screen video |
| `feedback.video.play` | Play video |
| `feedback.video.delete` | Delete |
| `feedback.video.note` | The video shows everything on the screen. It is kept for 90 days. |
| `feedback.video.note_audio` | The video shows everything on the screen and includes your microphone audio. It is kept for 90 days. |
| `feedback.video.mic_active` | Microphone on |
| `feedback.video.mic_muted_notice` | Microphone access is off. Recorded without sound. |
| `feedback.video.trim` | Trim to the last 20 s |
| `feedback.video.trim_needed` | This video is too large. Trim it to the last 20 seconds. |
| `feedback.video.error.declined` | Screen recording was not allowed. You can try again. |
| `feedback.video.error.unavailable` | Screen recording is not available right now. |
| `feedback.video.error.failed` | The screen recording failed. Try again. |
| `feedback.video.error.too_short` | The video was too short. Record at least 1 second. |
| `feedback.video.error.too_large` | The video is still too large. Try a shorter recording. |
| `feedback.form.error.audio_invalid` | Remove the voice note and try again. |
| `feedback.form.error.video_invalid` | Remove the video and try again. |
| `feedback.form.preview` | Preview |
| `feedback.form.error.message_empty` | Write a few words first. |
| `feedback.form.error.message_too_long` | Make it shorter. The limit is 5000 characters. |
| `feedback.form.error.title_too_long` | Make the title shorter. The limit is 120 characters. |
| `feedback.form.error.email_invalid` | Check the email address. |
| `feedback.form.error.required` | This field is required. |
| `feedback.form.error.too_large` | Your note is too long. Make it shorter. |
| `feedback.preview.title` | Preview |
| `feedback.preview.lead` | This is everything we receive. |
| `feedback.preview.also_sent` | Also sent |
| `feedback.preview.os` | Phone system |
| `feedback.preview.app_version` | App version |
| `feedback.preview.language` | Language |
| `feedback.preview.private` | Only the {app} team sees this. No photos, files, or other app data are sent. |
| `feedback.preview.private_screenshot` | Only the {app} team sees this. The screenshot is kept for 90 days. |
| `feedback.preview.private_video` | Only the {app} team sees this. The video is kept for 90 days. |
| `feedback.preview.voice_note` | The voice note is kept for 90 days. |
| `feedback.preview.public` | This will be posted publicly on GitHub. Do not include private data. |
| `feedback.preview.github_link` | Post with my GitHub account |
| `feedback.preview.github_note` | The screenshot is not included. |
| `feedback.preview.send` | Send |
| `feedback.draft.waiting` | One note is waiting |
| `feedback.draft.not_sent` | "{title}". Not sent yet. |
| `feedback.draft.sendNow` | Send now |
| `feedback.draft.discard` | Discard |
| `feedback.settings.shake` | Shake to send feedback |
| `feedback.settings.shake.detail` | Shake your phone on any screen to open Send feedback. |
| `feedback.settings.bubble` | Show feedback button |
| `feedback.settings.bubble.detail` | A small button that floats over every screen. |
| `feedback.bubble.label` | Send feedback |
| `feedback.common.done` | Done |
| `feedback.common.close` | Close |
| `feedback.common.back` | Back |
| `feedback.result.view_on_github` | View on GitHub |
| `feedback.issue.field` | Field |
| `feedback.issue.value` | Value |

Result pages (`feedback.status.<kind>.title` / `.body`):

| Kind | Title | Body | Secondary |
| :--- | :--- | :--- | :--- |
| `delivered` | Sent. Thank you. | We read every note. If you added your email, we may write back. | none |
| `retry` | Not sent yet | Your note is saved on this phone. {app} tries again the next time you open it. | Send now |
| `rejected` | Not sent | Something in your note was not accepted. Check it and try again. | Edit (back to form) |
| `tooLarge` | Not sent | Your note is too long. Make it shorter and try again. | Edit |
| `mediaUnavailable` | Not sent | This app can't receive attachments right now. Remove them and send again. | Edit |
| `disabled` | Not sent | Feedback is turned off for this version of {app}. | Discard |
| `unexpected` | Not sent | Something went wrong. Try again later. | Discard |

Extra keys: `feedback.status.edit` "Edit". Pages use the `feedback.common.done` primary button.

## 6. Test IDs

The contract test IDs plus: `feedback.bubble`, `feedback.result.title`, `feedback.result.done`, `feedback.result.secondary`, `feedback.draft.panel`, `feedback.form.close`.

Video IDs (prefix `feedback.video.`): `record`, `stop`, `timer`, `row`, `thumbnail`, `duration`, `play`, `delete`, `note`, `trim`, `trim_offer`, `error`, `preview`, `player`, `player.close`.
iOS: `accessibilityIdentifier`. Android: `Modifier.testTag` with `testTagsAsResourceId = true` on the SDK root.

## 7. Layout

```
Package.swift                 iOS package, product "FeedbackDuck"
Sources/FeedbackDuck/         Core (models, client, store, diagnostics, beta gate) + UI + triggers
Tests/FeedbackDuckTests/      Swift Testing, loads contract/vectors.json
android/                      Gradle build, module :sdk (namespace com.eslamx.feedbackduck)
contract/                     feedback.v2.schema.json + vectors.json
scripts/verify.sh             Runs both platforms
scripts/vendor-into.sh        Copies a tagged snapshot into an app repo
```

No third-party runtime dependencies on either platform. Android may use AndroidX core, activity-compose, lifecycle, and the Compose BOM (no Material 3 components on screens: plain Compose foundation so the look matches iOS).

## 8. Review Amendments

These rules close the cross-model review findings. They win over earlier sections.

1. **One send at a time per `reportId`.** A runtime-wide in-flight set (process singleton) guards every send path: Send, Send now, launch retry. A second send of an id that is in flight does nothing and the UI shows the sending state.
2. **Results apply to the matching draft only.** Recording an attempt, a result, or a clear changes the stored draft only when its `reportId` equals the request `reportId`. Clear uses the request id, never an id from the response body.
3. **Sends outlive the UI.** The send and its result handling run in an SDK-owned scope (iOS: an unstructured `Task` held by the runtime, Android: a runtime `CoroutineScope(SupervisorJob() + Dispatchers.IO)`), not in a view or composition scope. Rotation, dark-mode change, or closing the UI never cancels a send. `isSending` resets in a `finally` path. A reopened form shows the sending state for an in-flight id.
4. **No file IO or PackageManager calls on the main thread** (Android). The draft store and diagnostics run on `Dispatchers.IO`.
5. **The draft store never throws into the host.** Write errors are caught. The caller gets "not saved". `installId` stays stable in memory for the session. When a save fails before Send, the send still runs. A `retry` result then shows the body `feedback.status.retry.body_unsaved`: "Not sent. We could not save your note on this phone. Copy it before you close this page." with the message text selectable on the Result page.
6. **Never overwrite an unreadable draft file.** When the file exists and the read fails (IO error, or a `schemaVersion` newer than the SDK knows), the store refuses writes for the session. Quarantine (`.corrupt`) only after a JSON parse failure. Both platforms keep the draft and `installId` in ONE file.
7. **Redirects are not followed** on either platform. Any 3xx maps to `unexpected(status)`.
8. **Rejected field.** After `rejected(field)` and Edit, the form shows the hint for `field` when it is `title`, `email`, or `message` (`feedback.form.error.<field>_invalid`, English "Check this field."). Other or nil fields show no hint.
9. **Spinner placement.** The button that started the action shows the progress. Labels: the Preview back button is "Back" (`feedback.common.back`).
10. **Bubble insets.** The clamp and snap use all four safe insets (start and end too). On iOS compute in the real layout direction: no forced LTR.
11. **Keyboard.** Moving Form → Preview clears focus and hides the keyboard. Android hides the bubble with `WindowInsets.isImeVisible` and documents that the host must call `enableEdgeToEdge()`. iOS hides it on `keyboardWillShow`/`keyboardWillHide`.
12. **Shake focus.** iOS never calls `becomeFirstResponder` while the keyboard is visible or another responder is first responder. It tries again on `keyboardDidHide`.
13. **Presentation state.** `isPresented` turns true only after the UI appears and false when it goes away (iOS presentation completion and dismissal, Android Activity `onStart`/`onDestroy` with `isFinishing`). A failed presentation leaves it false. Debug builds assert when `present()` runs before `configure`.
14. **Accessibility.** Default fonts scale with Dynamic Type / font scale (iOS `Font.custom(_:size:relativeTo:)` or system styles, Android `sp`). Page titles have the heading trait / `semantics { heading() }`. Every text field has a semantic label equal to its visible label. The segmented control allows 2 lines.
15. **iOS privacy manifest.** The package ships `Resources/PrivacyInfo.xcprivacy`: `NSPrivacyAccessedAPICategoryUserDefaults` reason `CA92.1`, the collected data types (user content, email, diagnostics, photos, audio), tracking `false`. `NSPrivacyCollectedDataTypeAudioData` (linked `false`, tracking `false`, app functionality) covers the optional voice note (v3.0.0). `NSPrivacyCollectedDataTypePhotosorVideos` (linked `false`, tracking `false`, app functionality) covers the optional screen video (v3.2.0).
16. **Vector tests compare every key present in `expect`** (`message`, `title`, `email` with `null` meaning absent, `error`, `kind`, `field`, `retryAfter`, `issueUrl`, `status`). A missing comparison is a test bug.

## 9. Screenshots

Visual spec approved for the screenshots feature. These rules win over earlier sections.

### 9.1 Config and wire
- Config field `fields.screenshot: FeedbackDuckFieldMode`, default `optional`.
  `.off` or a public repo turns the feature off: no capture, no row.
- Wire: `POST <endpoint>/v2/feedback` as `application/json` with `"v": 2` and all text fields. Media goes straight to R2 first:
  `POST <endpoint>/v2/uploads` returns one presigned PUT URL per kind, the client PUTs the bytes to `<account>.r2.cloudflarestorage.com`, and the report then names the returned IDs in `"media"`. This needs Worker v4.0.0 or later. An older Worker has no `/v2/uploads` and answers `unexpected`.
- `media` keys: `screenshot`, `audio`, `video`, one ID each. Media bytes never enter the Worker.
- Limits: decoded JPEG 1 to 460800 bytes, each side 1 to 2048 px. Audio 1 to 524288 bytes, duration 1 to 120 s (120000 ms), mono AAC-LC 24 kbps. Video 1 to 4194304 bytes, duration 1 to 30 s (30000 ms). The 16384-byte body rule applies to the JSON body alone, never the media bytes. A JPEG over 460800 bytes gives `screenshotTooLarge`. Audio over 524288 bytes gives `audioTooLarge`. Video over 4194304 bytes gives `videoTooLarge`.
- `message` may be empty only when the `audio` or `video` media ID is present.
- Request timeout: 8 s for the JSON report. The uploads call uses 30 s. A media PUT uses 30 s, or 120 s for video.
- A `503` `uploads_not_configured` from `/v2/uploads` gives `mediaUnavailable`.
- `rejected(field: "screenshot")` (server `invalid:screenshot`) shows `feedback.form.error.screenshot_invalid` under the screenshot row after Edit. `rejected(field: "audio")` (server `invalid:audio`) shows `feedback.form.error.audio_invalid` after Edit (extends rule 8.8).

### 9.2 Capture
- Capture at the trigger (bubble tap, shake, `present()`), BEFORE the SDK UI shows. The bubble must never be in the image: hide it, let one frame render, then capture.
- iOS: the key window of the foreground-active scene, `UIGraphicsImageRenderer` + `drawHierarchy(in:afterScreenUpdates: true)`, on the main actor.
- Android: `PixelCopy.request(window, ...)` on the resumed host Activity window (API 26+), off the main thread for the scale step. When the host window has `FLAG_SECURE`, do not capture.
- Scale the capture so the long side is at most 1600 px. Keep it in memory only (runtime singleton), never on disk before the user attaches it.
- Capture failure or timeout (500 ms) → no screenshot, the row stays hidden. Never block or delay the form for more than 500 ms.
- Drop the in-memory capture when the UI closes, and after a send result.

### 9.3 Form row (mockup frames 1, 2, 6)
- Above the Preview button, only when a capture exists: a card (`inset` fill, `cardRadius`) with a 56x100 thumbnail (`controlRadius` 8, 1 px `line` border), label `feedback.form.screenshot`, detail `feedback.form.screenshot.detail`, and a switch. The switch is OFF by default.
- Switch ON → a secondary button `feedback.form.screenshot.markup` (height 54) under the card opens the editor. Switch OFF → no screenshot is sent. The marks stay in memory while the form is open.
- The whole card is one accessibility element with the switch trait/role. Test IDs: `feedback.form.screenshot` (the switch), `feedback.form.screenshot.thumb`, `feedback.form.screenshot.markup`.

### 9.4 Editor (mockup frames 3, 4)
- Full page pushed from the Form. Top bar: back icon (start, discards the changes of this editor visit), title `feedback.editor.title`, text button `feedback.common.done` (end).
- The image fits the space between the top bar and the toolbar on an `inset` background. Test ID `feedback.editor.canvas`.
- Toolbar: Pen, Box, Hide, Undo (icon + label, inline vector icons). The selected tool uses `accent` fill and `onAccent` content. Pen is selected when the editor opens. Undo removes the last mark and is disabled when there are no marks. Muted hint under the toolbar: `feedback.editor.hint`.
- Marks: Pen = freehand path. Box = drag a rectangle outline. Hide = drag a solid `#000000` rectangle. Mark color `#E5484D` in both themes. Stroke width = 0.6 % of the image long side, minimum 3 px. A Box or Hide smaller than 8x8 image px is dropped. Store mark coordinates in image pixels (normalized at the view boundary).
- Marks draw in the order the user made them.
- Editing again starts from the ORIGINAL capture plus the current marks, so Undo works across visits. Done replaces the marks list.
- Done burns the marks into a new bitmap and encodes the JPEG: long side max 1600 px, quality 0.75, then 0.65, 0.55, 0.5; if still over 460800 bytes, long side 1200 px at 0.6. No metadata (no EXIF, no GPS). Encode off the main thread.
- Only the final JPEG leaves the editor. The original capture and the marks never go to disk.

### 9.5 Preview (mockup frame 5)
- When attached: a panel with the small-caps label `feedback.preview.screenshot` and the final JPEG at panel width, `cardRadius` corners. Test ID `feedback.preview.screenshot`.
- The note line uses `feedback.preview.private_screenshot` instead of `feedback.preview.private` when a screenshot is attached.

### 9.6 Draft
- `schemaVersion` 3 stores the clean wire `report` plus optional `screenshot` (JPEG base64) and `voiceNote` (`audio` `.m4a` base64, `durationMs`, `dictated`) inside the ONE draft file. The store reads version 1, 2, and 3. Rule 8.6 stays: a newer version refuses writes.
- Send, Send now, and launch retry send the stored attachments again. Clearing the draft removes them.
- If the save with attachments fails, rule 8.5 applies.

### 9.7 Privacy
- iOS `PrivacyInfo.xcprivacy` adds `NSPrivacyCollectedDataTypePhotosorVideos` (linked `false`, tracking `false`, purpose `NSPrivacyCollectedDataTypePurposeAppFunctionality`).
- README: host apps add Photos (optional, user-initiated) to the App Store privacy form and the Play Data safety form, and name Cloudflare R2 storage with a 180-day expiry on their privacy page.

### 9.8 Strings

| Key | English |
| :--- | :--- |
| `feedback.form.screenshot` | Attach screenshot |
| `feedback.form.screenshot.detail` | Of the screen you were on. You can hide private parts. |
| `feedback.form.screenshot.markup` | Mark up |
| `feedback.form.error.screenshot_invalid` | Remove the screenshot and try again. |
| `feedback.editor.title` | Mark up |
| `feedback.editor.pen` | Pen |
| `feedback.editor.box` | Box |
| `feedback.editor.hide` | Hide |
| `feedback.editor.undo` | Undo |
| `feedback.editor.hint` | Hide covers private parts in black before the image leaves this phone. |
| `feedback.editor.canvas` | Screenshot. Drag to mark it. |
| `feedback.preview.screenshot` | Screenshot |
| `feedback.preview.private_screenshot` | Only the {app} team sees this. The screenshot is kept for 90 days. |

Test IDs (add to section 6): `feedback.form.screenshot`, `feedback.form.screenshot.thumb`, `feedback.form.screenshot.markup`, `feedback.editor.canvas`, `feedback.editor.pen`, `feedback.editor.box`, `feedback.editor.hide`, `feedback.editor.undo`, `feedback.editor.done`, `feedback.preview.screenshot`.

### 9.9 Tests
- Vectors: `validation` entries may carry `screenshotBytes: n` (attach a dummy screenshot of n decoded bytes). Status vector `400 invalid:screenshot`.
- Unit tests on both platforms: the encoder stays at or under 460800 bytes for a noisy 1600x3200 bitmap, the JPEG starts with `FF D8 FF` and has no APP1 Exif segment, a Hide mark makes its pixels black in the output, draft v1 → v2 read, the request JSON keeps the 16384 rule without the screenshot.

### 9.10 Footer
- The Form page shows one centered line at the end of the scroll content, under the inline Preview button: the Feedback Duck mark (14 pt/dp, mono, `muted` color) and `feedback.footer.brand` "Sent with Feedback Duck" (13 pt/sp, `muted`). Not shown on Preview, Editor, or Result.
- Mark: the Feedback Duck mono mark as an inline vector (iOS `Path` or `Shape`, Android `ImageVector`). No image files.
- Config `branding: Bool`, default `true`. `false` hides the line.
- Decorative for screen readers except the text (the mark has no label). Test ID `feedback.footer`.

### 9.11 Review Amendments
These rules close the cross-model review of the screenshot work. They win over 9.1-9.10.

1. **Done never loses marks.** If burn or encode fails, the editor stays open, keeps the marks, and shows `feedback.form.error.screenshot_invalid`. Both platforms.
2. **Metadata strip fails closed (iOS).** Any anomaly (not a JPEG, no marker, truncated or bad segment length) returns nil, which counts as an encode failure. Keep SOI, APP0, DQT, SOF, DHT, DRI, SOS and scan data. Drop APP1-APP15 and COM everywhere, also between scans. Stop at EOI and drop trailing bytes. Android `Bitmap.compress` output gets the same check in a test.
3. **Edit after a failed send keeps the screenshot editable (both).** When an attached JPEG exists, the row stays, the switch stays ON, and Mark up opens the editor with the sent JPEG as the source (marks start empty). Switch OFF removes it.
4. **Hide is pixel-exact.** Hide rectangles snap outward (floor left/top, ceil right/bottom) and grow by 2 px on each side. No anti-aliasing for Hide. At the 1200 px step, re-render from the original capture with scaled marks and the same snapping.
5. **One capture per presentation.** A "presenting" flag stays set from the trigger until the UI appears or the presentation fails. A second trigger in that window does nothing. Android uses an atomic compare-and-set.
6. **Capture budget is real.** Measure the elapsed time of the capture. Over 500 ms → drop the image (no row). iOS keeps the capture gate alive for the whole await.
7. **Bubble hide is confirmed (Android).** Capture only after the bubble reports two drawn frames with `isCapturing == true`, with the 500 ms budget as the limit.
8. **Memory.** Recycle the full-window bitmap after scaling (Android). Never keep more than the scaled capture plus the final JPEG.
9. **Encoder ladder (both, exact):** long side 1600 at quality 0.75, 0.65, 0.55, 0.50; then 1200 at 0.60, 0.50, 0.40. Still over 460800 bytes → encode failure (rule 1).
10. **Editor Done turns the switch ON (both).** Back and swipe-back discard the changes of this visit. Block interactive back while saving.
11. **Preview data never carries the base64.** Exclude `screenshot` from preview rows and from any "exact JSON" preview text. Show the image only.
12. **Tests:** crafted JPEGs for the stripper (EXIF with GPS, APP13, COM, truncated segment, trailing bytes); Android capture path with a fake PixelCopy and frame seam (timeout, late callback, FLAG_SECURE with a laid-out decor view); Hide edge pixels are pure black after encode at both ladder sizes.

### 9.12 Fixes. These rules win over 9.2 and 9.11.6.
1. **Form keyboard (iOS).** The form `ScrollView` uses `.scrollDismissesKeyboard(.interactively)`. A keyboard toolbar shows one trailing button `feedback.common.done` (test ID `feedback.keyboard.done`) that clears focus. The user can always reach the screenshot row and Preview. Android: no change (system Back hides the keyboard). Holdout: open form → type in "What happened?" → Done → screenshot switch is tappable.
2. **Late capture attaches (Android).** Cause: on a loaded device, PixelCopy plus scale can take more than 500 ms, so the first capture was lost.
   - At 500 ms the form still opens without the row, as before.
   - A PixelCopy that started before 500 ms keeps running. It has a hard cap of 3000 ms from the trigger.
   - A capture that has not reached `PixelCopy.request` at 500 ms never starts.
   - When the late capture finishes, the SDK attaches it to the open form of the same launch token. The row appears with the switch OFF. Focus and text stay as they are.
   - Drop the late capture and recycle its bitmaps when it passes the cap, when the form closed, when the launch token changed, or when a capture already exists.
3. **Capture budget (iOS).** `drawHierarchy` blocks the main thread, so the form already waited. Keep a capture that finished within 3000 ms. Drop it only past 3000 ms.
4. **Tests (Android).** Use the fake PixelCopy and frame seam. Callback at 700 ms → form opens without a capture, then the row appears with the switch OFF. Callback at 3100 ms → dropped and recycled. Form closed before the callback → recycled, not attached. Frame wait still pending at 500 ms → PixelCopy is never requested.

### 9.13 Bubble Mark
These rules win over the speech-bubble icon rule in section 3.
- **Mark source:** Show the Feedback Duck mark (`feedback-duck-mono.svg`) inside the 52 pt/dp bubble using the inline vector (`FeedbackDuckMark` on iOS with even-odd fill, `FeedbackDuckMarkVector` on Android).
- **Color and contrast:** Fill the mark with `onAccent` on the `accent` circle. Host apps keep their own `accent` and `onAccent` colors.
- **Size:** Render the mark in a 36.5 pt/dp box (about 30 pt/dp visible width across the 512x512 viewBox).
- **Optical centering:** Shift the 512x512 mark by physical `(-0.7, +0.55)` pt/dp so the visible bounds (`x` 56..476, `y` 54..443) sit optically centered in both LTR and RTL.
- **Accessibility:** Mark the duck graphic as decorative for screen readers (`accessibilityHidden(true)` on iOS, `contentDescription = null` on Android). Keep the bubble label "Send feedback", button trait/role, test ID `feedback.bubble`, and minimum target 48 pt/dp.
- **Config independence:** `branding: false` hides only the form footer line (section 9.10). It does not hide the bubble mark.

## 10. Voice Notes

Behavior spec for voice recording and on-device dictation.

### 10.1 Wire and config
- v3.2.0 sends media straight to R2. The flow is `POST <endpoint>/v2/uploads`, one `PUT` per file, then `POST <endpoint>/v2/feedback` as JSON with media IDs (`media.audio`). The multipart form stays for SDK v3.0 and v3.1 clients only.
- `audio` carries raw `.m4a` bytes (`audio/mp4`, AAC-LC, mono, 24 kbps, max 524288 bytes, max 120 s).
- `report` JSON keeps `"v": 2` and adds optional `"dictated": true`.
- `message` may be empty only when audio or a video is attached. Server responses are unchanged.
- New config option `fields.voice`: `off | optional`, default `off`. Same name on iOS and Android.

### 10.2 UI behavior spec
- **a. Mic button visibility:** Show a mic button next to the message field only when `fields.voice == optional` and `publicRepo` is unset. On Android, the host app manifest must also declare `RECORD_AUDIO`, or the mic stays hidden.
- **b. Permissions:** Tapping the mic requests microphone permission on first use only. On iOS, it also requests speech permission. If permission is denied, show `feedback.form.voice.permission_denied` inline. Typing still works.
- **c. Recording and live transcription:** During recording, the mic becomes a stop button with a live `M:SS` timer. Recording stops automatically at `2:00` with a soft haptic. Live partial transcripts appear in the message field when on-device transcription is available. iOS 26+ uses `SpeechAnalyzer` and `SpeechTranscriber`. Android API 33+ uses on-device `SpeechRecognizer` fed from an `AudioRecord` stream via `EXTRA_AUDIO_SOURCE`. Otherwise, record audio only.
- **d. Single capture guarantee:** One recording produces both the transcript and the AAC `.m4a` file. Transcription never leaves the device.
- **e. Post-recording toggle:** After stop, show an `"Attach my voice note"` toggle, default `off`. When text comes from dictation, set `"dictated": true` in `report`.
- **f. Preview and retention:** The voice row shows play/pause, duration, delete, and the note `"The voice note is kept for 90 days."` Send is allowed with an empty message only when a voice note is attached.
- **g. Host app requirements:** iOS host apps must add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` to `Info.plist`. Android host apps must declare `android.permission.RECORD_AUDIO`. The Android SDK manifest must not declare `RECORD_AUDIO`. When voice notes can be sent, host apps must declare Apple `"Audio Data"` and Google Play `"Voice or sound recordings"` as optional, user-initiated, app functionality, not linked, and no tracking. On-device transcription alone adds no store privacy label.

### 10.3 Voice string keys
Same keys on both platforms (Android replaces `.` with `_`).

| Key | Purpose | English default |
| :--- | :--- | :--- |
| `feedback.form.voice.mic` | Mic button accessibility label | `Record voice note` |
| `feedback.form.voice.stop` | Stop recording accessibility label | `Stop recording` |
| `feedback.form.voice.permission_denied` | Inline note when mic permission is denied | `Microphone access is off. You can still type your note.` |
| `feedback.form.voice.attach` | Toggle to attach recorded audio | `Attach my voice note` |
| `feedback.form.voice.title` | Voice note row title | `Voice note` |
| `feedback.form.voice.delete` | Delete voice note action | `Delete` |
| `feedback.preview.voice_note` | Retention note on preview | `The voice note is kept for 90 days.` |
| `feedback.form.error.audio_invalid` | Error hint when audio fails or is rejected | `Remove the voice note and try again.` |

## 11. Migrating from v2 to v3

SDK v3.0.0 is a clean breaking release with no aliases or fallback shims.

| Concept | v2.x | v3.0.0 |
| :--- | :--- | :--- |
| `FeedbackDuckConfig.endpoint` | Full path `https://<domain>/v1/feedback` | Base Worker URL `https://<domain>` (posts to `/v2/feedback`) |
| Request wire format | `POST` `application/json` with `"v": 1` | `POST` `multipart/form-data` with `report` (`"v": 2`), `screenshot`, `audio` |
| Screenshot wire field | Top-level base64 string inside JSON | Raw `image/jpeg` part `screenshot`, removed from JSON |
| Voice input config | Not present | `fields.voice` (`off` default, or `optional`) |
| Dictation flag in `report` | Not present | Optional `"dictated": true` boolean in `report` JSON |
| Empty message rule | Always rejected | Allowed only when `audio` is attached |
| Android `FeedbackTransport` | `post(url: String, body: String, ...)` | Multipart byte payload and `Content-Type` header |
| Draft file `schemaVersion` | `2` (legacy `screenshot` in report) | `3` (stores attachments outside `report`, reads v1, v2, v3) |

## 12. Screen Video

Opt-in screen recording for private repositories. Both platforms ship the same
rules, keys, and limits.

### 12.1 Config and entry points
- `fields.video`: `off | optional`, default `off`. A public repo forces `off`.
- `fields.videoAudio`: `bool`, default `false`. Opt-in microphone narration
  inside screen video. Activates only when `fields.video == optional`,
  `fields.videoAudio == true`, and the repo is private. A public repo forces
  `false`.
- When `fields.videoAudio == false`, the SDK never checks or requests
  microphone permission for screen video, and host apps need no microphone
  permission entries or Audio Data privacy declarations.
- When `fields.videoAudio == true`, host apps must declare
  `NSMicrophoneUsageDescription` (iOS) or `android.permission.RECORD_AUDIO`
  (Android) and declare Audio Data in store privacy labels. If the host omits
  the OS permission, the SDK logs one warning and records muted video without
  crashing. If the user denies microphone permission (or mic capture drops at
  runtime), the SDK records muted video and shows
  `feedback.video.mic_muted_notice`.
- The form shows `feedback.video.record` only when `fields.video == optional`,
  the repo is private, and the platform can record (iOS
  `RPScreenRecorder.isAvailable`, Android compositor available).
- A long-press on the bubble without movement starts a recording with a
  medium haptic. A move of 6 pt/dp cancels the long-press and keeps the drag.
  The bubble also offers the accessibility action `feedback.video.record`.
  With video off, the long-press does nothing.
- The form hides while recording. A stop pill shows the `m:ss` timer, a stop
  icon (`feedback.video.stop`), and a live microphone indicator
  (`feedback.video.mic_active`) when mic audio is active. Stop returns to the
  form with the video row. A start from the bubble opens the form after stop.
- The recording stops and keeps the clip on: the 30 s cap (soft haptic),
  background, an audio interruption, screen lock, rotation, a system stop, or
  3 capture errors in a row. A clip under 1 s is dropped with
  `feedback.video.error.too_short`.
- A declined iOS consent alert returns to the form with
  `feedback.video.error.declined`. It is never a dialog.

### 12.2 Format and size guard
- H.264 in `.mp4`, 720 px short side with the aspect ratio kept and even
  dimensions, 1 Mbps target, up to 30 fps. iOS sets
  `shouldOptimizeForNetworkUse = true` (`moov` first).
- Video-only by default (`fields.videoAudio == false`). When
  `fields.videoAudio == true` and microphone capture succeeds, mono AAC-LC
  audio (64 kbps) from the device microphone is muxed into the same `.mp4`
  (app playback audio is never recorded).
- Over 4 MiB after stop: one re-encode at 700 kbps (preserving the audio track
  when present). Still over: the form offers `feedback.video.trim` (last 20 s,
  700 kbps, preserving the retimed audio track). Still over: reject with
  `feedback.video.error.too_large`.
- The video row and the preview show `feedback.video.note` for muted clips,
  and `feedback.video.note_audio` when the clip contains an audio track.

### 12.3 Report rules
- A report with a video may have an empty message on a private repo. On Android the video must then be 5 seconds or longer.
- The Worker builds the issue title. When the message is empty it uses
  `<Type>: Screen video (0:24)`. When a voice note and a video both exist and
  the message is empty, the voice-note title wins.
- The waiting-draft label falls back to `Screen video (0:24)` and then to
  `Voice note (0:20)`, with the voice note first when both exist.

### 12.4 Drafts
- `schemaVersion` 4. The clip is a sidecar `.mp4` in the draft folder. The JSON
  keeps only the relative path, `durationMs`, `sizeBytes`, and optional
  `hasAudio` (defaults to `false` when omitted by older drafts).
- On iOS, when `fields.videoAudio == true` and microphone permission is
  granted, the SDK snapshots the host `AVAudioSession` and activates
  `.playAndRecord` with `.defaultToSpeaker`, `.mixWithOthers`, and
  `.allowBluetoothA2DP`, restoring the snapshot on stop or cancel.
- Schema versions 1 to 3 still load. A missing sidecar file drops the clip
  silently.
- Delete the sidecar on send success, on discard, and when the user deletes the
  clip.

### 12.5 Host app requirements
- No new permission and no `Info.plist` key: ReplayKit in-app capture and the
  Android window compositor ask for no permission.
- Declare Apple **Photos or Videos** and Google Play **Videos** (optional,
  user-initiated, app functionality, no tracking). "Not linked to identity" is
  true only when the email field is empty.
- Media retention is 90 days for screenshots, voice notes, and videos.
