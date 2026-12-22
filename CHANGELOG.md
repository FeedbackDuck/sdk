# Changelog

All notable changes to the Feedback Duck SDK.

## 3.3.2 - 2026-12-22

### Fixed

- Android: a screen video shorter than 5 seconds now needs a few words or a voice note before it can go. The form shows a note under the video. A video of 5 seconds or more can still go alone. Google Play test robots sent 2 to 3 second videos without text after each upload, and the 3.3.1 Test Lab check did not stop them. New string key `feedback.form.video.notice.needs_text`. FeedbackDuck/sdk#43.
- Android: dragging the floating feedback bubble in right-to-left (RTL) locales such as Arabic now follows the user's finger instead of moving in reverse, and resting and snapped edges align on the expected physical side. The Flutter and React Native wrappers include the fixed Android sources. FeedbackDuck/sdk#41.
- Android: the form shows the notices for a recording that is too short or that failed, also when no clip exists. FeedbackDuck/sdk#20.
- iOS: a new video session no longer deletes a temp clip that is younger than 60 seconds. Before, it deleted every clip in the cache folder, so a reconfigure or a new recording could delete a clip that a form or an upload still used. The rule now matches Android. FeedbackDuck/sdk#30.
- CI: the iOS tests and the iOS Maestro smoke flows no longer fail at random on slow macOS runners. FeedbackDuck/sdk#30.

## 3.3.1 - 2026-12-14

### Fixed

- Android: Google Play pre-launch report robots no longer send empty feedback reports. On a Firebase Test Lab device (`Settings.System` `firebase.test.lab` is `"true"`), the SDK turns the bubble and shake off, ignores `setBubbleEnabled` and `setShakeEnabled`, ignores `present()`, and never starts a screen recording. Before, the robot crawler long-pressed the bubble on each new Play upload and sent a 2-second video-only report. FeedbackDuck/sdk#31.
- The Flutter and React Native wrappers include the fixed Android sources.

## 3.3.0 - 2026-12-10

### Added

- Opt-in microphone audio inside screen video (`fields.videoAudio`, default `false`). Activates only when `fields.video` is `optional`, `fields.videoAudio` is `true`, and the repository is private. Public repositories force `videoAudio` off. FeedbackDuck/sdk#25.
- Muted hosts (`videoAudio = false`) need zero microphone permissions and zero Audio Data store declarations.
- Host apps that omit `NSMicrophoneUsageDescription` (iOS) or `RECORD_AUDIO` (Android), or users who deny microphone permission, fall back cleanly to muted video without crashing.
- Floating stop pill shows a live microphone indicator (`feedback.video.mic_active`) when microphone capture is active, and the preview shows `feedback.video.note_audio` when the clip carries audio.
- Size-guard re-encode and 20-second trim preserve and retime the microphone audio track on both iOS and Android.
- Flutter (`FeedbackDuckFields.videoAudio` + Pigeon `WireFields`) and React Native / Expo (`fields.videoAudio` + Expo config plugin `videoAudio: true`) wrappers aligned to `3.3.0`.

### Changed

- Android floating stop pill now renders a stop icon button matching iOS instead of text "Stop".

### Fixed

- iOS: long-pressing the floating duck bubble when using `.feedbackDuck()` now starts screen video recording when `fields.video` is `.optional`, matching `attachOverlay()` and Android. FeedbackDuck/sdk#23.

## 3.2.2 - 2026-12-09

### Fixed

- Android: the app no longer crashes when a screen recording starts (`fields.video = optional`). The stop pill window now puts the `ViewTreeLifecycleOwner` and the `ViewTreeSavedStateRegistryOwner` on the popup root view. Compose reads the owners from that root when it builds the window recomposer. Before, the owners sat only on the pill `ComposeView`, and the first frame traversal threw `IllegalStateException`. Dismiss removes the owners that show installed. FeedbackDuck/sdk#19.
- The Flutter and React Native wrappers include the fixed Android sources.

## 3.2.1 - 2026-12-09

### Fixed

- iOS: the app no longer crashes when the user allows the screen recording alert. The ReplayKit sample handler, the start and stop completions, and the `isAvailable` and `isRecording` KVO handlers are now nonisolated `@Sendable` closures. Before, Swift 6 gave them main-actor isolation, and the first video buffer on ReplayKit's background queue failed the runtime isolation check (`EXC_BREAKPOINT` in `dispatch_assert_queue`). FeedbackDuck/sdk#14.
- Android is not affected. The Flutter and React Native wrappers include the fixed iOS sources.

## 3.2.0 - 2026-12-08

Media now goes straight to R2 with presigned URLs. The Worker reads no media bytes. This is a clean break: the SDK no longer sends `multipart/form-data`, and it needs **Worker v4.0.0 or later**.

### Breaking changes

| Concept | v3.1.0 | v3.2.0 |
| :--- | :--- | :--- |
| Report with media | `POST /v2/feedback` as `multipart/form-data` | `POST /v2/uploads`, then one `PUT` per file to `<account>.r2.cloudflarestorage.com`, then `POST /v2/feedback` with `"media"` IDs |
| Report without media | `multipart/form-data` with one `report` part | `application/json` |
| `POST /v2/feedback` body cap | 16384 bytes for the `report` part | 16384 bytes for the JSON body alone, media excluded |
| Media kinds | screenshot, audio | screenshot, audio, video |
| Upload URL check | none | `https` only, `PUT` only, host is not the endpoint host |
| `POST /v2/feedback` timeout | 30 s with media, else 8 s | 8 s always |

### Added

- Screen video recording, opt-in with `fields.video = optional` (default `off`, private repos only). Entry points: a "Record screen" button in the form and a still long-press on the bubble, plus the accessibility action "Record screen" on the bubble. The form hides while recording and a stop pill shows the `m:ss` timer. Stop returns to the form with a thumbnail, duration, play, and delete. Cap 30 s with a soft haptic. Background, an audio interruption, screen lock, rotation, a system stop, or 3 capture errors in a row stop the recording and keep the clip. A clip under 1 s is dropped with an inline notice.
- iOS capture uses ReplayKit `startCapture` into `AVAssetWriter`: H.264 MP4, 720 px short side, 1 Mbps, up to 30 fps, `moov` at the start, no audio track. "Record screen" hides when `RPScreenRecorder.isAvailable` is false. A declined consent alert returns to the form with an inline notice. The bubble hides while recording. The stop pill lives in the SDK's own window.
- Android capture uses a 10 fps `PixelCopy` + shared `SurfaceView` compositor sampler into an EGL + `MediaCodec` H.264 encoder and `MediaMuxer` (720 px short side, 1 Mbps CBR, no audio track, no MediaProjection, no new permission). The bubble hides while recording and the stop pill sits in its own `PopupWindow`.
- Flutter and React Native wrappers add `FeedbackDuckVideoMode` and `fields.video` (default `off`, private repos only, native UI).
- Size guard: over 4 MiB, one re-encode at 700 kbps. Still over: "Trim to the last 20 s". Still over: an inline notice.
- A report with a video may have an empty message on a private repo. The draft label falls back to `Screen video (0:24)`; when a voice note and a video both exist, the voice-note label wins.
- New strings `feedback.video.*` (record, stop, timer label, title, play, delete, retention note, trim, and error notices) in iOS `Localizable.xcstrings` and Android `strings.xml`, with host overrides.
- Draft `schemaVersion` 4: the clip is a sidecar `.mp4` in the draft folder. The JSON keeps only the relative path, duration, and size. Schema 1 to 3 still load. A missing sidecar drops the clip silently. Send success, discard, and clip delete remove the file.
- Media retention is now 90 days for screenshots, voice notes, and videos (was 180). The Preview notes say 90.
- `NSPrivacyCollectedDataTypePhotosorVideos` (linked `false`, tracking `false`, app functionality) in the iOS privacy manifest.
- `mediaUnavailable` result for `503` `uploads_not_configured` from `/v2/uploads`. New strings `feedback.status.mediaUnavailable.title` and `.body`: "This app can't receive attachments right now. Remove them and send again." The draft stays, like `rejected`.
- Optional video clip on the report model: `VideoClip` with `fileURL`, `durationMs`, and `sizeBytes` (iOS and Android). The video uploads from its file. Caps: `maximumVideoBytes` 4194304, `maximumVideoDurationMs` 30000. Validation errors: `videoTooLarge`, `videoInvalid`.
- Video progress callback on send (iOS `send(report, onVideoProgress:)`), 0.0 to 1.0, at most about 10 calls per second.
- Uploaded media IDs stay in memory per `reportId` for 75 minutes after the presigned URLs expire. A retry of the same report skips the uploads. `delivered`, `rejected`, `disabled`, and `mediaUnavailable` drop the entry.
- Media PUT retry rules: a network error or 5xx retries the same URL twice (1 s, then 3 s). A `403` asks for new URLs once, for the failed kinds only. `412` counts as done. A report `400 missing:<kind>` re-uploads once inside the same send.
- `contract/vectors.json` version 3: an `uploads` section replaces `multipart`, with one request example per media mix plus the upload status and report vectors.

### Fixed

- iOS: the floating duck bubble follows the finger 1:1 while dragging, with no lag. The drag no longer competes with a `Button` tap, the pass-through window hit area updates without a second layout pass, and the drag direction is correct in RTL. A tap still opens the form. FeedbackDuck/sdk#6.
- Android screenshots now include SurfaceView content (Flutter, video players, maps). FeedbackDuck/sdk#4.

### Removed

- The multipart body builder, its content types, and the multipart contract vectors.

## 3.1.0 - 2026-12-07

### Added

- Host-less overlay attach API for Flutter, React Native, UIKit, and Android Views (`FeedbackDuck.attachOverlay()` / `detachOverlay()` on iOS, `FeedbackDuck.attachOverlay(activity)` / `detachOverlay(activity)` on Android).
- Passthrough overlay window on iOS (`canBecomeKey == false`, `.normal + 1`) with scene activation handling and host-window shake detection.
- Passthrough `ComposeView` decor-view overlay on Android with fallback `ViewTreeLifecycleOwner` and `ViewTreeSavedStateRegistryOwner` support for plain `Activity` and `FlutterActivity`.
- Flutter plugin `feedback_duck` 3.1.0 in `flutter/`, installed from Git (`path: flutter`, `ref: v3.1.0`). See `flutter/CHANGELOG.md`.
- React Native / Expo module `@feedback-duck/react-native` 3.1.0 in `react-native/`, installed from the GitHub release tarball. See `react-native/CHANGELOG.md`.
- GitHub Actions: `verify.yml` (Linux gate, then macOS) and `device-smoke.yml` (Flutter and React Native example apps on an Android emulator and an iOS simulator, one Maestro flow each).

### Changed

- iOS resources resolve through `FeedbackDuckBundle` for SwiftPM and the CocoaPods `FeedbackDuckResources` bundle.
- Android `attachOverlay` runs on the main thread and skips an activity that finished before that turn.
- `scripts/verify-flutter.sh` and `scripts/verify-react-native.sh` accept `SKIP_ANDROID_BUILD` and `SKIP_IOS_BUILD`. `scripts/sync-flutter.sh --check` exits non-zero on drift.

## 3.0.0 - 2026-12-06

Adds v2 multipart submission, voice configuration, and attachment separation. This is a clean breaking release with no deprecated aliases.

### Added

- Voice input (opt-in with `fields.voice = optional`, private repos only). The user taps the mic and talks for up to 2:00. Live text comes from on-device transcription (iOS 26+ `SpeechTranscriber`, Android 13+ on-device `SpeechRecognizer`). Older systems record without text.
- Optional voice note: the same recording as AAC `.m4a` (mono, 24 kbps). The "Attach my voice note" toggle is off by default. Preview has play, pause, and delete.
- iOS `PrivacyInfo.xcprivacy` declares `NSPrivacyCollectedDataTypeAudioData` (not linked, no tracking, app functionality).
- Host apps that turn voice on add `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` (iOS) or `RECORD_AUDIO` (Android).

### Breaking changes

| Concept | v2.x | v3.0.0 |
| :--- | :--- | :--- |
| `FeedbackDuckConfig.endpoint` | Full path `https://<domain>/v1/feedback` | Base Worker URL `https://<domain>` (posts to `/v2/feedback`) |
| Request wire format | `POST` `application/json` with `"v": 1` | `POST` `multipart/form-data` with `report` (`"v": 2`), `screenshot`, `audio` |
| Screenshot wire field | Top-level base64 string inside JSON | Raw `image/jpeg` part `screenshot`, removed from JSON |
| Voice input config | Not present | `fields.voice` (`off` default, or `optional`) |
| Dictation flag in `report` | Not present | Optional `"dictated": true` boolean in `report` JSON |
| Empty message rule | Always rejected | Allowed only when `audio` is attached |
| Android `FeedbackTransport` | `post(url: String, body: String, ...)` | Multipart byte payload (`FeedbackHttpRequest`) |
| Draft file `schemaVersion` | `2` (legacy `screenshot` in report) | `3` (stores attachments outside `report`; reads v1, v2, v3) |

### Added

- `FeedbackDuckConfig.fields.voice` (`off` default, or `optional`), forced `off` on public repos.
- `VoiceNote` attachment support (`audio/mp4`, AAC-LC `.m4a` mono 24 kbps, max 524288 bytes, max 120 s).
- Multipart client with random `FeedbackDuck-<UUID>` boundary and 30 s timeout when `screenshot` or `audio` is attached.
- Eight voice string keys and English defaults on iOS (`Localizable.xcstrings`) and Android (`strings.xml`).
- `contract/feedback.v2.schema.json` and shared `multipart` and voice test vectors in `contract/vectors.json`.

### Changed

- `docs/API.md` specifies the v3 contract, multipart wire format, voice behavior spec, and `v2 -> v3` migration guide.
- Local draft persistence uses `schemaVersion: 3`, keeps `report` clean, and reads legacy v1 and v2 drafts.

## 2.1.0 - 2026-12-06

### Changed

- The form no longer pins the Preview button and footer above the keyboard.
  The button and the footer line now sit at the end of the scroll content, so
  the keyboard never covers a field or the screenshot row. Same on iOS and
  Android.

### Added

- `FeedbackDuckConfig.previewPlacement`: `inline` (default) or `topBar`.
  `topBar` puts Preview in the top bar, opposite Close, so it stays visible
  while the user types.

## 2.0.0 - 2026-12-05

Adds customization and public-repo support. This is a breaking release. The
wire contract does not change. The type values stay `bug`, `idea`, and `other`.

### Breaking changes

The old flat flags and their mapping code are removed. The SDK has no 1.x
users, so no alias remains.

| v1.x | v2.0.0 |
| :--- | :--- |
| `FeedbackDuckConfig(..., isPublicRepo: true)` | `FeedbackDuckConfig(..., publicRepo: FeedbackDuckPublicRepo(slug: "owner/name"))` |
| `FeedbackDuckConfig(..., isPublicRepo = true)` | `FeedbackDuckConfig(..., publicRepo = FeedbackDuckPublicRepo("owner/name"))` |
| `screenshots: false` | `fields: FeedbackDuckFields(screenshot: .off)` |
| `screenshots = false` | `fields = FeedbackDuckFields(screenshot = FeedbackDuckFieldMode.Off)` |
| Deprecated iOS initializer | The one initializer with grouped options |
| `branding` (no change) | `branding` (no change) |

### Added

- `FeedbackDuckConfig.fields` controls `title`, `email`, and `screenshot` with
  `off`, `optional`, or `required`. `markup` turns the screenshot editor on or
  off.
- `FeedbackDuckConfig.types` is an ordered list of `FeedbackDuckTypeOption`.
  Apps can rename, reorder, hide, and set an icon for each type.
- `FeedbackDuckConfig.sounds` plays two CC0 quacks. Quack A plays on open and
  Quack B plays after a successful send. Apps can replace each sound or turn
  sounds off.
- `FeedbackDuckConfig.strings` overrides any SDK string. Android supports the
  override map.
- `FeedbackDuckConfig.publicRepo` adds an `owner/name` slug. Public repos show a
  public warning, hide the email field, and show a prefilled GitHub issue link.
- The thanks page shows "View on GitHub" when the Worker returns a trusted
  `issueUrl`.
- Shared prefilled-URL vectors in `contract/vectors.json`.
- Quack sound sources and processing steps in `sounds/LICENSES.md`.
- Tests for type lists, required-field gating, string lookup, prefilled URLs,
  link validation, and sound gating.

### Changed

- Quack A plays only on a bubble tap or shake. A programmatic `present()` is
  silent. A quack plays only after the UI starts.
- iOS uses System Sound Services. It changes no audio session, mixes with other
  audio, and obeys the silent switch.
- Android uses `SoundPool` with sonification attributes. It loads in the
  background and releases with the SDK runtime.
- The preview link and the thanks link require a valid `owner/name` slug. The
  thanks link also requires scheme `https` and host exactly `github.com`.
- `feedback.preview.public` now reads "This will be posted publicly on GitHub.
  Do not include private data."
- iOS string lookup reads the app `Localizable` before the SDK bundle.
- Android string lookup reads the app override map, then the merged resource,
  then the SDK default.

## 1.0.0 - 2026-12-05

First public release. iOS and Android SDK with optional screenshots, markup,
drafts, shake, floating bubble, and the Feedback Duck Worker contract.