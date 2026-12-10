import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/messages.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'ios/feedback_duck/Sources/feedback_duck/Messages.g.swift',
    swiftOptions: SwiftOptions(),
    kotlinOut:
        'android/src/main/kotlin/com/eslamx/feedbackduck/flutter/Messages.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.eslamx.feedbackduck.flutter'),
    dartPackageName: 'feedback_duck',
  ),
)
enum WireTrigger { off, beta, on }

enum WireFieldMode { off, optional, required }

enum WireVoiceMode { off, optional }

enum WireVideoMode { off, optional }

enum WireTypeKind { bug, idea, other }

enum WirePreviewPlacement { inline, topBar }

enum WireSoundSourceKind { none, bundled, asset }

class WireFields {
  WireFields({
    required this.title,
    required this.email,
    required this.screenshot,
    required this.markup,
    required this.voice,
    required this.video,
    required this.videoAudio,
  });

  WireFieldMode title;
  WireFieldMode email;
  WireFieldMode screenshot;
  bool markup;
  WireVoiceMode voice;
  // Appended after `voice` so existing wire field order does not move.
  WireVideoMode video;
  // Appended after `video` so existing wire field order does not move.
  bool videoAudio;
}

class WireTypeOption {
  WireTypeOption({
    required this.kind,
    this.label,
    this.iosIcon,
    this.androidIcon,
  });

  WireTypeKind kind;
  String? label;
  String? iosIcon;
  String? androidIcon;
}

class WireSoundSource {
  WireSoundSource({required this.kind, this.assetPath});

  WireSoundSourceKind kind;
  String? assetPath;
}

class WireSounds {
  WireSounds({required this.enabled, required this.open, required this.sent});

  bool enabled;
  WireSoundSource open;
  WireSoundSource sent;
}

class WirePalette {
  WirePalette({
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

  int background;
  int surface;
  int inset;
  int ink;
  int muted;
  int line;
  int accent;
  int onAccent;
  int danger;
}

class WireTheme {
  WireTheme({
    required this.light,
    required this.dark,
    required this.cardRadius,
    required this.controlRadius,
    this.titleFontFamily,
    this.bodyFontFamily,
  });

  WirePalette light;
  WirePalette dark;
  double cardRadius;
  double controlRadius;
  String? titleFontFamily;
  String? bodyFontFamily;
}

class WireConfig {
  WireConfig({
    required this.appId,
    required this.appName,
    required this.endpoint,
    this.publicRepoSlug,
    required this.bubble,
    required this.shake,
    required this.bubbleBottomInset,
    required this.fields,
    required this.types,
    required this.sounds,
    required this.strings,
    required this.theme,
    required this.branding,
    required this.previewPlacement,
  });

  String appId;
  String appName;
  String endpoint;
  String? publicRepoSlug;
  WireTrigger bubble;
  WireTrigger shake;
  double bubbleBottomInset;
  WireFields fields;
  List<WireTypeOption> types;
  WireSounds sounds;
  Map<String, String> strings;
  WireTheme theme;
  bool branding;
  WirePreviewPlacement previewPlacement;
}

class WireState {
  WireState({
    required this.bubbleEnabled,
    required this.shakeEnabled,
    required this.hasWaitingDraft,
    required this.isPresented,
  });

  bool bubbleEnabled;
  bool shakeEnabled;
  bool hasWaitingDraft;
  bool isPresented;
}

@HostApi()
abstract class FeedbackDuckHostApi {
  WireState configure(WireConfig config, bool attachOverlay);

  void present();

  WireState setBubbleEnabled(bool enabled);

  WireState setShakeEnabled(bool enabled);

  void attachOverlay();

  void detachOverlay();

  WireState getState();
}

@FlutterApi()
abstract class FeedbackDuckFlutterApi {
  void onStateChanged(WireState state);
}
