import 'dart:async';
import 'dart:ui';

import 'package:feedback_duck/feedback_duck.dart';
import 'package:feedback_duck/src/messages.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeHostApi extends FeedbackDuckHostApi {
  WireConfig? lastConfig;
  bool? lastAttachOverlay;
  int configureCalls = 0;
  int presentCalls = 0;
  int attachOverlayCalls = 0;
  int detachOverlayCalls = 0;
  bool? lastBubbleEnabled;
  bool? lastShakeEnabled;

  WireState nextConfigureState = WireState(
    bubbleEnabled: true,
    shakeEnabled: true,
    hasWaitingDraft: false,
    isPresented: false,
  );

  WireState currentState = WireState(
    bubbleEnabled: false,
    shakeEnabled: false,
    hasWaitingDraft: false,
    isPresented: false,
  );

  @override
  Future<WireState> configure(WireConfig config, bool attachOverlay) async {
    configureCalls += 1;
    lastConfig = config;
    lastAttachOverlay = attachOverlay;
    if (!FeedbackDuckConfig.isValidEndpoint(config.endpoint)) {
      currentState = WireState(
        bubbleEnabled: false,
        shakeEnabled: false,
        hasWaitingDraft: false,
        isPresented: false,
      );
      return currentState;
    }
    currentState = nextConfigureState;
    return currentState;
  }

  @override
  Future<void> present() async {
    presentCalls += 1;
  }

  @override
  Future<WireState> setBubbleEnabled(bool enabled) async {
    lastBubbleEnabled = enabled;
    currentState = WireState(
      bubbleEnabled: enabled,
      shakeEnabled: currentState.shakeEnabled,
      hasWaitingDraft: currentState.hasWaitingDraft,
      isPresented: currentState.isPresented,
    );
    return currentState;
  }

  @override
  Future<WireState> setShakeEnabled(bool enabled) async {
    lastShakeEnabled = enabled;
    currentState = WireState(
      bubbleEnabled: currentState.bubbleEnabled,
      shakeEnabled: enabled,
      hasWaitingDraft: currentState.hasWaitingDraft,
      isPresented: currentState.isPresented,
    );
    return currentState;
  }

  @override
  Future<void> attachOverlay() async {
    attachOverlayCalls += 1;
  }

  @override
  Future<void> detachOverlay() async {
    detachOverlayCalls += 1;
  }

  @override
  Future<WireState> getState() async => currentState;
}

void main() {
  late _FakeHostApi fakeHostApi;

  setUp(() {
    fakeHostApi = _FakeHostApi();
    FeedbackDuck.setHostApiForTesting(fakeHostApi);
  });

  tearDown(() {
    FeedbackDuck.setHostApiForTesting(null);
  });

  group('FeedbackDuckConfig validation', () {
    test('accepts valid https endpoints and rejects invalid ones', () {
      expect(
        FeedbackDuckConfig.isValidEndpoint('https://feedback.example.com'),
        isTrue,
      );
      expect(
        FeedbackDuckConfig.isValidEndpoint(
          'https://feedback.example.com:8443/base',
        ),
        isTrue,
      );

      expect(
        FeedbackDuckConfig.isValidEndpoint('http://feedback.example.com'),
        isFalse,
      );
      expect(FeedbackDuckConfig.isValidEndpoint(''), isFalse);
      expect(
        FeedbackDuckConfig.isValidEndpoint('https://user@feedback.example.com'),
        isFalse,
      );
      expect(
        FeedbackDuckConfig.isValidEndpoint('https://feedback.example.com /'),
        isFalse,
      );
      expect(FeedbackDuckConfig.isValidEndpoint('https://'), isFalse);
    });

    test('validates appId pattern and length', () {
      expect(FeedbackDuckConfig.isValidAppId('my-app-1'), isTrue);
      expect(FeedbackDuckConfig.isValidAppId('a' * 64), isTrue);

      expect(FeedbackDuckConfig.isValidAppId(''), isFalse);
      expect(FeedbackDuckConfig.isValidAppId('MyApp'), isFalse);
      expect(FeedbackDuckConfig.isValidAppId('my_app'), isFalse);
      expect(FeedbackDuckConfig.isValidAppId('a' * 65), isFalse);
    });
  });

  group('FeedbackDuckFields equality', () {
    test('defaults are equal and include video off', () {
      const FeedbackDuckFields a = FeedbackDuckFields();
      const FeedbackDuckFields b = FeedbackDuckFields();

      expect(a.video, FeedbackDuckVideoMode.off);
      expect(a.videoAudio, isFalse);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('videoAudio participates in == and hashCode', () {
      const FeedbackDuckFields muted = FeedbackDuckFields(
        video: FeedbackDuckVideoMode.optional,
      );
      const FeedbackDuckFields withAudio = FeedbackDuckFields(
        video: FeedbackDuckVideoMode.optional,
        videoAudio: true,
      );
      const FeedbackDuckFields withAudioTwin = FeedbackDuckFields(
        video: FeedbackDuckVideoMode.optional,
        videoAudio: true,
      );

      expect(muted, isNot(withAudio));
      expect(withAudio, withAudioTwin);
      expect(withAudio.hashCode, withAudioTwin.hashCode);
      expect(<FeedbackDuckFields>{muted, withAudio}.length, 2);
    });

    test('video participates in == and hashCode', () {
      const FeedbackDuckFields videoOff = FeedbackDuckFields();
      const FeedbackDuckFields videoOptional = FeedbackDuckFields(
        video: FeedbackDuckVideoMode.optional,
      );
      const FeedbackDuckFields videoOptionalTwin = FeedbackDuckFields(
        video: FeedbackDuckVideoMode.optional,
      );

      expect(videoOff, isNot(videoOptional));
      expect(videoOptional, videoOptionalTwin);
      expect(videoOptional.hashCode, videoOptionalTwin.hashCode);
      expect(<FeedbackDuckFields>{videoOff, videoOptional}.length, 2);
    });

    test('config equality sees fields.video', () {
      const FeedbackDuckConfig videoOff = FeedbackDuckConfig(
        appId: 'demo-app',
        appName: 'Demo App',
        endpoint: 'https://feedback.example.com',
      );
      const FeedbackDuckConfig videoOptional = FeedbackDuckConfig(
        appId: 'demo-app',
        appName: 'Demo App',
        endpoint: 'https://feedback.example.com',
        fields: FeedbackDuckFields(video: FeedbackDuckVideoMode.optional),
      );

      expect(videoOff, isNot(videoOptional));
      expect(<FeedbackDuckConfig>{videoOff, videoOptional}.length, 2);
    });
  });

  group('Config mapping', () {
    test('maps default config values 1:1 to WireConfig', () async {
      await FeedbackDuck.configure(
        const FeedbackDuckConfig(
          appId: 'demo-app',
          appName: 'Demo App',
          endpoint: 'https://feedback.example.com',
        ),
      );

      expect(fakeHostApi.configureCalls, 1);
      expect(fakeHostApi.lastAttachOverlay, isTrue);

      final WireConfig wire = fakeHostApi.lastConfig!;
      expect(wire.appId, 'demo-app');
      expect(wire.appName, 'Demo App');
      expect(wire.endpoint, 'https://feedback.example.com');
      expect(wire.publicRepoSlug, isNull);
      expect(wire.bubble, WireTrigger.beta);
      expect(wire.shake, WireTrigger.beta);
      expect(wire.bubbleBottomInset, 100);
      expect(wire.branding, isTrue);
      expect(wire.previewPlacement, WirePreviewPlacement.inline);

      expect(wire.fields.title, WireFieldMode.optional);
      expect(wire.fields.email, WireFieldMode.optional);
      expect(wire.fields.screenshot, WireFieldMode.optional);
      expect(wire.fields.markup, isTrue);
      expect(wire.fields.voice, WireVoiceMode.off);
      expect(wire.fields.video, WireVideoMode.off);
      expect(wire.fields.videoAudio, isFalse);

      expect(wire.types.map((t) => t.kind), <WireTypeKind>[
        WireTypeKind.bug,
        WireTypeKind.idea,
        WireTypeKind.other,
      ]);
      expect(wire.sounds.enabled, isTrue);
      expect(wire.sounds.open.kind, WireSoundSourceKind.bundled);
      expect(wire.sounds.sent.kind, WireSoundSourceKind.bundled);
      expect(wire.strings, isEmpty);

      expect(wire.theme.cardRadius, 14);
      expect(wire.theme.controlRadius, 12);
      expect(wire.theme.light.accent, 0xFF495464);
      expect(wire.theme.dark.background, 0xFF14171C);
    });

    test(
      'maps custom config groups including icons, sounds, and theme',
      () async {
        const customPalette = FeedbackDuckPalette(
          background: Color(0xFF112233),
          surface: Color(0xFF223344),
          inset: Color(0xFF334455),
          ink: Color(0xFF445566),
          muted: Color(0xFF556677),
          line: Color(0xFF667788),
          accent: Color(0xFF778899),
          onAccent: Color(0xFF8899AA),
          danger: Color(0xFF99AABB),
        );

        await FeedbackDuck.configure(
          const FeedbackDuckConfig(
            appId: 'custom-app',
            appName: 'Custom App',
            endpoint: 'https://feedback.example.com',
            publicRepo: FeedbackDuckPublicRepo('my-org/my-repo'),
            bubble: FeedbackDuckTrigger.on,
            shake: FeedbackDuckTrigger.off,
            bubbleBottomInset: 140,
            fields: FeedbackDuckFields(
              title: FeedbackDuckFieldMode.required,
              email: FeedbackDuckFieldMode.off,
              screenshot: FeedbackDuckFieldMode.required,
              markup: false,
              voice: FeedbackDuckVoiceMode.optional,
              video: FeedbackDuckVideoMode.optional,
              videoAudio: true,
            ),
            types: <FeedbackDuckTypeOption>[
              FeedbackDuckTypeOption(
                kind: FeedbackDuckTypeKind.bug,
                label: 'Problem',
                icon: FeedbackDuckTypeIcon(
                  ios: 'exclamationmark.triangle',
                  android: 'warning',
                ),
              ),
              FeedbackDuckTypeOption(
                kind: FeedbackDuckTypeKind.idea,
                label: 'Request',
              ),
            ],
            sounds: FeedbackDuckSounds(
              enabled: true,
              open: null,
              sent: FeedbackDuckSoundSource.asset('assets/sounds/sent.caf'),
            ),
            strings: <String, String>{
              'feedback.row.title': 'Send a note to {app}',
            },
            theme: FeedbackDuckTheme(
              light: customPalette,
              dark: customPalette,
              cardRadius: 20,
              controlRadius: 16,
              titleFontFamily: 'Inter',
              bodyFontFamily: 'Roboto',
            ),
            branding: false,
            previewPlacement: FeedbackDuckPreviewPlacement.topBar,
          ),
          attachOverlay: false,
        );

        expect(fakeHostApi.lastAttachOverlay, isFalse);
        final WireConfig wire = fakeHostApi.lastConfig!;
        expect(wire.publicRepoSlug, 'my-org/my-repo');
        expect(wire.bubble, WireTrigger.on);
        expect(wire.shake, WireTrigger.off);
        expect(wire.bubbleBottomInset, 140);
        expect(wire.branding, isFalse);
        expect(wire.previewPlacement, WirePreviewPlacement.topBar);

        expect(wire.fields.title, WireFieldMode.required);
        expect(wire.fields.email, WireFieldMode.off);
        expect(wire.fields.screenshot, WireFieldMode.required);
        expect(wire.fields.markup, isFalse);
        expect(wire.fields.voice, WireVoiceMode.optional);
        expect(wire.fields.video, WireVideoMode.optional);
        // Public repos force videoAudio off on the wire.
        expect(wire.fields.videoAudio, isFalse);

        expect(wire.types.length, 2);
        expect(wire.types[0].kind, WireTypeKind.bug);
        expect(wire.types[0].label, 'Problem');
        expect(wire.types[0].iosIcon, 'exclamationmark.triangle');
        expect(wire.types[0].androidIcon, 'warning');
        expect(wire.types[1].kind, WireTypeKind.idea);
        expect(wire.types[1].label, 'Request');
        expect(wire.types[1].iosIcon, isNull);
        expect(wire.types[1].androidIcon, isNull);

        expect(wire.sounds.enabled, isTrue);
        expect(wire.sounds.open.kind, WireSoundSourceKind.none);
        expect(wire.sounds.open.assetPath, isNull);
        expect(wire.sounds.sent.kind, WireSoundSourceKind.asset);
        expect(wire.sounds.sent.assetPath, 'assets/sounds/sent.caf');

        expect(wire.strings['feedback.row.title'], 'Send a note to {app}');
        expect(wire.theme.light.background, 0xFF112233);
        expect(wire.theme.cardRadius, 20);
        expect(wire.theme.controlRadius, 16);
        expect(wire.theme.titleFontFamily, 'Inter');
        expect(wire.theme.bodyFontFamily, 'Roboto');
      },
    );

    test('preserves videoAudio true for private repos', () async {
      await FeedbackDuck.configure(
        const FeedbackDuckConfig(
          appId: 'private-app',
          appName: 'Private App',
          endpoint: 'https://feedback.example.com',
          fields: FeedbackDuckFields(
            video: FeedbackDuckVideoMode.optional,
            videoAudio: true,
          ),
        ),
      );

      final WireConfig wire = fakeHostApi.lastConfig!;
      expect(wire.fields.video, WireVideoMode.optional);
      expect(wire.fields.videoAudio, isTrue);
    });
  });

  group('Runtime actions and state updates', () {
    test('invalid endpoint logs and disables without throwing', () async {
      await FeedbackDuck.configure(
        const FeedbackDuckConfig(
          appId: 'demo-app',
          appName: 'Demo App',
          endpoint: 'https://feedback.example.com',
        ),
      );
      expect(FeedbackDuck.state.value.bubbleEnabled, isTrue);

      final List<String> printed = <String>[];
      final DebugPrintCallback originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) {
          printed.add(message);
        }
      };

      try {
        await FeedbackDuck.configure(
          const FeedbackDuckConfig(
            appId: 'demo-app',
            appName: 'Demo App',
            endpoint: 'http://insecure.example.com',
          ),
        );
      } finally {
        debugPrint = originalDebugPrint;
      }

      expect(
        printed.any((line) => line.contains('https URL with a host')),
        isTrue,
      );
      expect(FeedbackDuck.state.value, const FeedbackDuckState());
    });

    test('calls present, triggers, and overlay methods on host api', () async {
      await FeedbackDuck.configure(
        const FeedbackDuckConfig(
          appId: 'demo-app',
          appName: 'Demo App',
          endpoint: 'https://feedback.example.com',
        ),
      );

      await FeedbackDuck.present();
      expect(fakeHostApi.presentCalls, 1);

      await FeedbackDuck.setBubbleEnabled(false);
      expect(fakeHostApi.lastBubbleEnabled, isFalse);
      expect(FeedbackDuck.state.value.bubbleEnabled, isFalse);

      await FeedbackDuck.setShakeEnabled(false);
      expect(fakeHostApi.lastShakeEnabled, isFalse);
      expect(FeedbackDuck.state.value.shakeEnabled, isFalse);

      await FeedbackDuck.attachOverlay();
      await FeedbackDuck.detachOverlay();
      expect(fakeHostApi.attachOverlayCalls, 1);
      expect(fakeHostApi.detachOverlayCalls, 1);
    });

    test(
      'publishes native state changes to ValueListenable and stateStream',
      () async {
        final List<FeedbackDuckState> streamed = <FeedbackDuckState>[];
        final StreamSubscription<FeedbackDuckState> subscription = FeedbackDuck
            .stateStream
            .listen(streamed.add);

        FeedbackDuck.flutterApiForTesting.onStateChanged(
          WireState(
            bubbleEnabled: true,
            shakeEnabled: false,
            hasWaitingDraft: true,
            isPresented: true,
          ),
        );
        // Duplicate update should not emit a second event.
        FeedbackDuck.flutterApiForTesting.onStateChanged(
          WireState(
            bubbleEnabled: true,
            shakeEnabled: false,
            hasWaitingDraft: true,
            isPresented: true,
          ),
        );

        await pumpEventQueue();
        await subscription.cancel();

        const expected = FeedbackDuckState(
          bubbleEnabled: true,
          shakeEnabled: false,
          hasWaitingDraft: true,
          isPresented: true,
        );
        expect(FeedbackDuck.state.value, expected);
        expect(streamed, <FeedbackDuckState>[expected]);
      },
    );
  });
}
