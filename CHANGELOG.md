# Changelog

All notable changes to the Feedback Duck SDK.

## 1.1.0 - 2026-12-05

Adds customization and public-repo support. This release is additive. The wire
contract does not change. The type values stay `bug`, `idea`, and `other`.

### Added

- `FeedbackDuckConfig.fields` controls `title`, `email`, and `screenshot` with
  `off`, `optional`, or `required`. `markup` turns the screenshot editor on or
  off.
- `FeedbackDuckConfig.types` is an ordered list of `FeedbackDuckTypeOption`.
  Apps can rename, reorder, hide, and set an icon for each type.
- `FeedbackDuckConfig.sounds` plays two CC0 quacks. Quack A plays on open and
  Quack B plays after a successful send. Apps can replace each sound or turn
  sounds off.
- `FeedbackDuckConfig.strings` overrides any SDK string. Android now supports
  the override map.
- `FeedbackDuckConfig.publicRepo` adds a `owner/name` slug. Public repos show a
  public warning, hide the email field, and show a prefilled GitHub issue link.
- The thanks page shows "View on GitHub" when the Worker returns `issueUrl`.
- Shared prefilled-URL vectors in `contract/vectors.json`.
- Quack sound sources and processing steps in `sounds/LICENSES.md`.
- Tests for alias mapping, type lists, required-field gating, string lookup,
  prefilled URLs, and sound gating.

### Deprecated

- `screenshots` and `isPublicRepo` are deprecated. Use `fields.screenshot` and
  `publicRepo`.
- Flat `branding` and `strings` stay supported.

### Changed

- `feedback.preview.public` now reads "This will be posted publicly on GitHub.
  Do not include private data."
- iOS string lookup reads the app `Localizable` before the SDK bundle.
- Android string lookup reads the app override map, then the merged resource,
  then the SDK default.

## 1.0.0 - 2026-12-05

First public release. iOS and Android SDK with optional screenshots, markup,
drafts, shake, floating bubble, and the Feedback Duck Worker contract.