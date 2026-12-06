import 'dart:async';

import 'package:flutter/foundation.dart';

import 'config.dart';
import 'messages.g.dart';
import 'state.dart';
import 'wire_mapper.dart';

/// Public entrypoint for the Feedback Duck Flutter plugin.
abstract final class FeedbackDuck {
  static final ValueNotifier<FeedbackDuckState> _stateNotifier =
      ValueNotifier<FeedbackDuckState>(const FeedbackDuckState());
  static final StreamController<FeedbackDuckState> _stateController =
      StreamController<FeedbackDuckState>.broadcast();
  static final _FlutterApiHandler _flutterApiHandler = _FlutterApiHandler();

  static FeedbackDuckHostApi _hostApi = FeedbackDuckHostApi();
  static bool _hasCustomHostApi = false;
  static bool _flutterApiRegistered = false;

  /// Current SDK state as a [ValueListenable].
  static ValueListenable<FeedbackDuckState> get state => _stateNotifier;

  /// Broadcast stream emitting every [FeedbackDuckState] change.
  static Stream<FeedbackDuckState> get stateStream => _stateController.stream;

  /// Configures the native SDK once at launch and optionally attaches the
  /// floating bubble and shake overlay.
  static Future<void> configure(
    FeedbackDuckConfig config, {
    bool attachOverlay = true,
  }) async {
    assert(
      FeedbackDuckConfig.isValidAppId(config.appId),
      r'FeedbackDuckConfig.appId must match ^[a-z0-9-]+$ and be <= 64 characters.',
    );

    _ensureFlutterApiRegistered();

    final bool validEndpoint = FeedbackDuckConfig.isValidEndpoint(
      config.endpoint,
    );
    if (!validEndpoint) {
      debugPrint(
        'FeedbackDuck: FeedbackDuckConfig.endpoint must be an https URL with a host.',
      );
    }

    final WireState wireState = await _hostApi.configure(
      config.toWire(),
      attachOverlay,
    );
    if (!validEndpoint) {
      _publishState(const FeedbackDuckState());
      return;
    }
    _publishState(wireState.toPublic());
  }

  /// Presents the native feedback UI if not already open.
  static Future<void> present() => _hostApi.present();

  /// Updates and persists the user's floating bubble toggle choice.
  static Future<void> setBubbleEnabled(bool enabled) async {
    final WireState wireState = await _hostApi.setBubbleEnabled(enabled);
    _publishState(wireState.toPublic());
  }

  /// Updates and persists the user's shake-to-feedback toggle choice.
  static Future<void> setShakeEnabled(bool enabled) async {
    final WireState wireState = await _hostApi.setShakeEnabled(enabled);
    _publishState(wireState.toPublic());
  }

  /// Installs the floating bubble and shake trigger overlay on the host screen.
  static Future<void> attachOverlay() => _hostApi.attachOverlay();

  /// Removes the floating bubble and shake trigger overlay.
  static Future<void> detachOverlay() => _hostApi.detachOverlay();

  /// Replaces the Pigeon host API in unit tests.
  @visibleForTesting
  static void setHostApiForTesting(
    FeedbackDuckHostApi? api, {
    bool resetState = true,
  }) {
    if (api == null) {
      _hostApi = FeedbackDuckHostApi();
      _hasCustomHostApi = false;
    } else {
      _hostApi = api;
      _hasCustomHostApi = true;
    }
    if (resetState) {
      _publishState(const FeedbackDuckState());
    }
  }

  /// Exposes the FlutterApi callback handler for unit tests.
  @visibleForTesting
  static FeedbackDuckFlutterApi get flutterApiForTesting => _flutterApiHandler;

  static void _ensureFlutterApiRegistered() {
    if (_hasCustomHostApi || _flutterApiRegistered) {
      return;
    }
    FeedbackDuckFlutterApi.setUp(_flutterApiHandler);
    _flutterApiRegistered = true;
  }

  static void _publishState(FeedbackDuckState next) {
    if (_stateNotifier.value == next) {
      return;
    }
    _stateNotifier.value = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }
}

final class _FlutterApiHandler implements FeedbackDuckFlutterApi {
  @override
  void onStateChanged(WireState state) {
    FeedbackDuck._publishState(state.toPublic());
  }
}
