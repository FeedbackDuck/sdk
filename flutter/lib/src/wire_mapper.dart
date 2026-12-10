import 'config.dart';
import 'messages.g.dart';
import 'state.dart';

/// Maps public Dart models to Pigeon wire DTOs and back.
extension WireConfigMapper on FeedbackDuckConfig {
  WireConfig toWire() {
    return WireConfig(
      appId: appId,
      appName: appName,
      endpoint: endpoint,
      publicRepoSlug: publicRepo?.slug,
      bubble: bubble.toWire(),
      shake: shake.toWire(),
      bubbleBottomInset: bubbleBottomInset,
      fields: fields.toWire(isPublicRepo: publicRepo != null),
      types: types.map((option) => option.toWire()).toList(growable: false),
      sounds: sounds.toWire(),
      strings: Map<String, String>.from(strings),
      theme: theme.toWire(),
      branding: branding,
      previewPlacement: previewPlacement.toWire(),
    );
  }
}

extension on FeedbackDuckTrigger {
  WireTrigger toWire() => switch (this) {
    FeedbackDuckTrigger.off => WireTrigger.off,
    FeedbackDuckTrigger.beta => WireTrigger.beta,
    FeedbackDuckTrigger.on => WireTrigger.on,
  };
}

extension on FeedbackDuckFieldMode {
  WireFieldMode toWire() => switch (this) {
    FeedbackDuckFieldMode.off => WireFieldMode.off,
    FeedbackDuckFieldMode.optional => WireFieldMode.optional,
    FeedbackDuckFieldMode.required => WireFieldMode.required,
  };
}

extension on FeedbackDuckVoiceMode {
  WireVoiceMode toWire() => switch (this) {
    FeedbackDuckVoiceMode.off => WireVoiceMode.off,
    FeedbackDuckVoiceMode.optional => WireVoiceMode.optional,
  };
}

extension on FeedbackDuckVideoMode {
  WireVideoMode toWire() => switch (this) {
    FeedbackDuckVideoMode.off => WireVideoMode.off,
    FeedbackDuckVideoMode.optional => WireVideoMode.optional,
  };
}

extension on FeedbackDuckFields {
  WireFields toWire({required bool isPublicRepo}) => WireFields(
    title: title.toWire(),
    email: email.toWire(),
    screenshot: screenshot.toWire(),
    markup: markup,
    voice: voice.toWire(),
    video: video.toWire(),
    videoAudio: isPublicRepo ? false : videoAudio,
  );
}

extension on FeedbackDuckTypeKind {
  WireTypeKind toWire() => switch (this) {
    FeedbackDuckTypeKind.bug => WireTypeKind.bug,
    FeedbackDuckTypeKind.idea => WireTypeKind.idea,
    FeedbackDuckTypeKind.other => WireTypeKind.other,
  };
}

extension on FeedbackDuckTypeOption {
  WireTypeOption toWire() => WireTypeOption(
    kind: kind.toWire(),
    label: label,
    iosIcon: icon?.ios,
    androidIcon: icon?.android,
  );
}

extension on FeedbackDuckPreviewPlacement {
  WirePreviewPlacement toWire() => switch (this) {
    FeedbackDuckPreviewPlacement.inline => WirePreviewPlacement.inline,
    FeedbackDuckPreviewPlacement.topBar => WirePreviewPlacement.topBar,
  };
}

extension on FeedbackDuckSoundSource? {
  WireSoundSource toWire() {
    return switch (this) {
      null => WireSoundSource(kind: WireSoundSourceKind.none),
      FeedbackDuckBundledSoundSource() => WireSoundSource(
        kind: WireSoundSourceKind.bundled,
      ),
      FeedbackDuckAssetSoundSource(:final assetPath) => WireSoundSource(
        kind: WireSoundSourceKind.asset,
        assetPath: assetPath,
      ),
    };
  }
}

extension on FeedbackDuckSounds {
  WireSounds toWire() =>
      WireSounds(enabled: enabled, open: open.toWire(), sent: sent.toWire());
}

extension on FeedbackDuckPalette {
  WirePalette toWire() => WirePalette(
    background: background.toARGB32(),
    surface: surface.toARGB32(),
    inset: inset.toARGB32(),
    ink: ink.toARGB32(),
    muted: muted.toARGB32(),
    line: line.toARGB32(),
    accent: accent.toARGB32(),
    onAccent: onAccent.toARGB32(),
    danger: danger.toARGB32(),
  );
}

extension on FeedbackDuckTheme {
  WireTheme toWire() => WireTheme(
    light: light.toWire(),
    dark: dark.toWire(),
    cardRadius: cardRadius,
    controlRadius: controlRadius,
    titleFontFamily: titleFontFamily,
    bodyFontFamily: bodyFontFamily,
  );
}

/// Maps wire state DTOs to [FeedbackDuckState].
extension WireStateMapper on WireState {
  FeedbackDuckState toPublic() {
    return FeedbackDuckState(
      bubbleEnabled: bubbleEnabled,
      shakeEnabled: shakeEnabled,
      hasWaitingDraft: hasWaitingDraft,
      isPresented: isPresented,
    );
  }
}
