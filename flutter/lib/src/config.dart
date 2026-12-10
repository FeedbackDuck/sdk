import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Controls how a trigger toggle behaves by default.
enum FeedbackDuckTrigger {
  /// Forced off. User toggle has no effect and state reads false.
  off,

  /// User toggle, defaulting ON in beta/debug builds and OFF otherwise.
  beta,

  /// User toggle, defaulting ON.
  on,
}

/// Controls whether one optional form field is hidden, optional, or required.
enum FeedbackDuckFieldMode {
  /// The field is hidden and its value is not sent.
  off,

  /// The field is shown and can stay empty.
  optional,

  /// The field is shown and must be filled before Preview.
  required,
}

/// Controls whether the optional voice note mic button is shown.
enum FeedbackDuckVoiceMode {
  /// Voice recording is hidden.
  off,

  /// The mic button is shown next to the message field.
  optional,
}

/// Controls whether the optional "Record screen" entry points are shown.
enum FeedbackDuckVideoMode {
  /// Screen recording is hidden.
  off,

  /// The form shows "Record screen", and a long-press on the bubble starts a
  /// recording.
  optional,
}

/// Visibility rules for the optional form fields.
///
/// The message is required unless a voice note or a video is attached.
@immutable
final class FeedbackDuckFields {
  /// Creates visibility rules for optional form fields.
  const FeedbackDuckFields({
    this.title = FeedbackDuckFieldMode.optional,
    this.email = FeedbackDuckFieldMode.optional,
    this.screenshot = FeedbackDuckFieldMode.optional,
    this.markup = true,
    this.voice = FeedbackDuckVoiceMode.off,
    this.video = FeedbackDuckVideoMode.off,
    this.videoAudio = false,
  });

  /// Title field mode.
  final FeedbackDuckFieldMode title;

  /// Email field mode.
  final FeedbackDuckFieldMode email;

  /// Screenshot attachment mode.
  final FeedbackDuckFieldMode screenshot;

  /// When false, the screenshot row has no Mark up button.
  final bool markup;

  /// Voice note recording mode.
  final FeedbackDuckVoiceMode voice;

  /// Screen video recording mode. Private repos only.
  final FeedbackDuckVideoMode video;

  /// Opt-in microphone audio inside screen video. Private repos only.
  ///
  /// Requires host microphone permission entries (`NSMicrophoneUsageDescription`
  /// on iOS and `RECORD_AUDIO` on Android). Defaults to `false`.
  final bool videoAudio;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckFields &&
            other.title == title &&
            other.email == email &&
            other.screenshot == screenshot &&
            other.markup == markup &&
            other.voice == voice &&
            other.video == video &&
            other.videoAudio == videoAudio);
  }

  @override
  int get hashCode =>
      Object.hash(title, email, screenshot, markup, voice, video, videoAudio);
}

/// The wire feedback kinds. The server still receives `bug`, `idea`, or `other`.
enum FeedbackDuckTypeKind { bug, idea, other }

/// Platform-specific icon names for a [FeedbackDuckTypeOption].
@immutable
final class FeedbackDuckTypeIcon {
  /// Creates platform-specific icon names.
  ///
  /// [ios] is an SF Symbol name. [android] is a Material icon name.
  const FeedbackDuckTypeIcon({this.ios, this.android});

  /// SF Symbol name on iOS (for example `'exclamationmark.triangle'`).
  final String? ios;

  /// Material icon name on Android (for example `'warning'` or `'bug_report'`).
  final String? android;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckTypeIcon &&
            other.ios == ios &&
            other.android == android);
  }

  @override
  int get hashCode => Object.hash(ios, android);
}

/// One entry in the ordered type picker.
@immutable
final class FeedbackDuckTypeOption {
  /// Creates a type option entry.
  const FeedbackDuckTypeOption({required this.kind, this.label, this.icon});

  /// The wire feedback kind.
  final FeedbackDuckTypeKind kind;

  /// Replaces the SDK label when set.
  final String? label;

  /// Optional platform-specific icon names.
  final FeedbackDuckTypeIcon? icon;

  /// Default ordered Bug, Idea, Other list.
  static const List<FeedbackDuckTypeOption> defaults = <FeedbackDuckTypeOption>[
    FeedbackDuckTypeOption(kind: FeedbackDuckTypeKind.bug),
    FeedbackDuckTypeOption(kind: FeedbackDuckTypeKind.idea),
    FeedbackDuckTypeOption(kind: FeedbackDuckTypeKind.other),
  ];

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckTypeOption &&
            other.kind == kind &&
            other.label == label &&
            other.icon == icon);
  }

  @override
  int get hashCode => Object.hash(kind, label, icon);
}

/// Where the form shows its Preview button.
enum FeedbackDuckPreviewPlacement {
  /// The button sits at the end of the form and scrolls with it.
  inline,

  /// The button sits in the top bar, opposite Close.
  topBar,
}

/// One sound source. A `null` sound on [FeedbackDuckSounds] turns that sound off.
@immutable
sealed class FeedbackDuckSoundSource {
  const FeedbackDuckSoundSource();

  /// The quack file inside the SDK bundle.
  const factory FeedbackDuckSoundSource.bundled() =
      FeedbackDuckBundledSoundSource;

  /// An audio asset path from the Flutter app bundle (for example `'assets/quack.caf'`).
  const factory FeedbackDuckSoundSource.asset(String assetPath) =
      FeedbackDuckAssetSoundSource;
}

/// The bundled SDK quack sound.
final class FeedbackDuckBundledSoundSource extends FeedbackDuckSoundSource {
  /// Creates a reference to the bundled SDK sound.
  const FeedbackDuckBundledSoundSource();

  @override
  bool operator ==(Object other) => other is FeedbackDuckBundledSoundSource;

  @override
  int get hashCode => runtimeType.hashCode;
}

/// A custom sound loaded from a Flutter asset path.
final class FeedbackDuckAssetSoundSource extends FeedbackDuckSoundSource {
  /// Creates a custom sound referencing [assetPath] in the Flutter bundle.
  const FeedbackDuckAssetSoundSource(this.assetPath);

  /// Asset path as declared in `pubspec.yaml`.
  final String assetPath;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckAssetSoundSource && other.assetPath == assetPath);
  }

  @override
  int get hashCode => assetPath.hashCode;
}

/// Quack sound options.
@immutable
final class FeedbackDuckSounds {
  /// Creates quack sound configuration.
  const FeedbackDuckSounds({
    this.enabled = true,
    this.open = const FeedbackDuckSoundSource.bundled(),
    this.sent = const FeedbackDuckSoundSource.bundled(),
  });

  /// Master toggle for Feedback Duck sound effects.
  final bool enabled;

  /// Sound played when the user opens the form via bubble or shake.
  final FeedbackDuckSoundSource? open;

  /// Sound played after a successful send.
  final FeedbackDuckSoundSource? sent;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckSounds &&
            other.enabled == enabled &&
            other.open == open &&
            other.sent == sent);
  }

  @override
  int get hashCode => Object.hash(enabled, open, sent);
}

/// A public GitHub repository target. The slug is `owner/name`.
@immutable
final class FeedbackDuckPublicRepo {
  /// Creates a public repository target with `owner/name` [slug].
  const FeedbackDuckPublicRepo(this.slug);

  /// Repository slug in `owner/name` format.
  final String slug;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckPublicRepo && other.slug == slug);
  }

  @override
  int get hashCode => slug.hashCode;
}

/// Color tokens for light or dark appearance.
@immutable
final class FeedbackDuckPalette {
  /// Creates a color palette for one theme mode.
  const FeedbackDuckPalette({
    required this.background,
    required this.surface,
    required this.inset,
    required this.ink,
    required this.muted,
    required this.line,
    required this.accent,
    required this.onAccent,
    required this.danger,
  });

  final Color background;
  final Color surface;
  final Color inset;
  final Color ink;
  final Color muted;
  final Color line;
  final Color accent;
  final Color onAccent;
  final Color danger;

  /// Default light palette matching the native SDKs.
  static const FeedbackDuckPalette defaultLight = FeedbackDuckPalette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    inset: Color(0xFFF4F5F7),
    ink: Color(0xFF22272F),
    muted: Color(0xFF5F6877),
    line: Color(0xFFE1E4E8),
    accent: Color(0xFF495464),
    onAccent: Color(0xFFFFFFFF),
    danger: Color(0xFFB3261E),
  );

  /// Default dark palette matching the native SDKs.
  static const FeedbackDuckPalette defaultDark = FeedbackDuckPalette(
    background: Color(0xFF14171C),
    surface: Color(0xFF1E222A),
    inset: Color(0xFF1A1E25),
    ink: Color(0xFFF4F4F2),
    muted: Color(0xFFA9B0BC),
    line: Color(0xFF2E343E),
    accent: Color(0xFFE8E8E8),
    onAccent: Color(0xFF14171C),
    danger: Color(0xFFF2B8B5),
  );

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckPalette &&
            other.background == background &&
            other.surface == surface &&
            other.inset == inset &&
            other.ink == ink &&
            other.muted == muted &&
            other.line == line &&
            other.accent == accent &&
            other.onAccent == onAccent &&
            other.danger == danger);
  }

  @override
  int get hashCode => Object.hash(
    background,
    surface,
    inset,
    ink,
    muted,
    line,
    accent,
    onAccent,
    danger,
  );
}

/// Visual theme tokens for Feedback Duck screens and bubble.
@immutable
final class FeedbackDuckTheme {
  /// Creates visual theme tokens.
  const FeedbackDuckTheme({
    this.light = FeedbackDuckPalette.defaultLight,
    this.dark = FeedbackDuckPalette.defaultDark,
    this.cardRadius = 14,
    this.controlRadius = 12,
    this.titleFontFamily,
    this.bodyFontFamily,
  });

  /// Palette used in light mode.
  final FeedbackDuckPalette light;

  /// Palette used in dark mode.
  final FeedbackDuckPalette dark;

  /// Corner radius for cards in logical points/dp.
  final double cardRadius;

  /// Corner radius for controls in logical points/dp.
  final double controlRadius;

  /// Optional custom font family name for screen titles.
  final String? titleFontFamily;

  /// Optional custom font family name for body text.
  final String? bodyFontFamily;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckTheme &&
            other.light == light &&
            other.dark == dark &&
            other.cardRadius == cardRadius &&
            other.controlRadius == controlRadius &&
            other.titleFontFamily == titleFontFamily &&
            other.bodyFontFamily == bodyFontFamily);
  }

  @override
  int get hashCode => Object.hash(
    light,
    dark,
    cardRadius,
    controlRadius,
    titleFontFamily,
    bodyFontFamily,
  );
}

/// Configuration passed to `FeedbackDuck.configure`.
@immutable
final class FeedbackDuckConfig {
  /// Creates a Feedback Duck configuration.
  const FeedbackDuckConfig({
    required this.appId,
    required this.appName,
    required this.endpoint,
    this.publicRepo,
    this.bubble = FeedbackDuckTrigger.beta,
    this.shake = FeedbackDuckTrigger.beta,
    this.bubbleBottomInset = 100,
    this.fields = const FeedbackDuckFields(),
    this.types = FeedbackDuckTypeOption.defaults,
    this.sounds = const FeedbackDuckSounds(),
    this.strings = const <String, String>{},
    this.theme = const FeedbackDuckTheme(),
    this.branding = true,
    this.previewPlacement = FeedbackDuckPreviewPlacement.inline,
  });

  static final RegExp _appIdPattern = RegExp(r'^[a-z0-9-]+$');
  static final RegExp _whitespacePattern = RegExp(r'\s');

  /// App identifier matching `^[a-z0-9-]+$`, max 64 characters.
  final String appId;

  /// Display name shown in privacy copy (for example `'My App'`).
  final String appName;

  /// Base Worker URL (`https://<domain>`). The SDK posts to `<endpoint>/v2/feedback`.
  final String endpoint;

  /// Public GitHub repository target. Forces email, screenshot, voice, video,
  /// and videoAudio off.
  final FeedbackDuckPublicRepo? publicRepo;

  /// Default behavior for the floating bubble toggle.
  final FeedbackDuckTrigger bubble;

  /// Default behavior for the shake-to-feedback toggle.
  final FeedbackDuckTrigger shake;

  /// Bottom exclusion zone in logical points/dp for the floating bubble.
  final double bubbleBottomInset;

  /// Optional field visibility rules.
  final FeedbackDuckFields fields;

  /// Ordered feedback type options.
  final List<FeedbackDuckTypeOption> types;

  /// Quack sound options.
  final FeedbackDuckSounds sounds;

  /// Dotted-key localized string overrides.
  final Map<String, String> strings;

  /// Visual theme tokens.
  final FeedbackDuckTheme theme;

  /// Shows the footer brand line when true.
  final bool branding;

  /// Placement of the Preview button on the form screen.
  final FeedbackDuckPreviewPlacement previewPlacement;

  /// Returns true when [appId] matches `^[a-z0-9-]+$` and is at most 64 characters.
  static bool isValidAppId(String appId) {
    return appId.isNotEmpty &&
        appId.length <= 64 &&
        _appIdPattern.hasMatch(appId);
  }

  /// Returns true when [endpoint] is an `https` URL with a non-empty host,
  /// no user info, and no whitespace.
  static bool isValidEndpoint(String endpoint) {
    if (endpoint.isEmpty || _whitespacePattern.hasMatch(endpoint)) {
      return false;
    }
    final Uri? uri = Uri.tryParse(endpoint);
    if (uri == null) {
      return false;
    }
    return uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckConfig &&
            other.appId == appId &&
            other.appName == appName &&
            other.endpoint == endpoint &&
            other.publicRepo == publicRepo &&
            other.bubble == bubble &&
            other.shake == shake &&
            other.bubbleBottomInset == bubbleBottomInset &&
            other.fields == fields &&
            listEquals(other.types, types) &&
            other.sounds == sounds &&
            mapEquals(other.strings, strings) &&
            other.theme == theme &&
            other.branding == branding &&
            other.previewPlacement == previewPlacement);
  }

  @override
  int get hashCode => Object.hash(
    appId,
    appName,
    endpoint,
    publicRepo,
    bubble,
    shake,
    bubbleBottomInset,
    fields,
    Object.hashAll(types),
    sounds,
    Object.hashAllUnordered(
      strings.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    theme,
    branding,
    previewPlacement,
  );
}
