# Changelog

All notable changes to the Feedback Duck SDK.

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