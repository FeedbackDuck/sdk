import 'package:flutter/foundation.dart';

/// Observable SDK preferences and presentation state.
@immutable
final class FeedbackDuckState {
  /// Creates an immutable state snapshot.
  const FeedbackDuckState({
    this.bubbleEnabled = false,
    this.shakeEnabled = false,
    this.hasWaitingDraft = false,
    this.isPresented = false,
  });

  /// Whether the floating feedback bubble is currently enabled.
  final bool bubbleEnabled;

  /// Whether shake-to-feedback is currently enabled.
  final bool shakeEnabled;

  /// Whether a pending feedback draft is stored on device.
  final bool hasWaitingDraft;

  /// Whether the native feedback UI is currently presented.
  final bool isPresented;

  /// Returns a copy of this state with the specified fields updated.
  FeedbackDuckState copyWith({
    bool? bubbleEnabled,
    bool? shakeEnabled,
    bool? hasWaitingDraft,
    bool? isPresented,
  }) {
    return FeedbackDuckState(
      bubbleEnabled: bubbleEnabled ?? this.bubbleEnabled,
      shakeEnabled: shakeEnabled ?? this.shakeEnabled,
      hasWaitingDraft: hasWaitingDraft ?? this.hasWaitingDraft,
      isPresented: isPresented ?? this.isPresented,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedbackDuckState &&
            other.bubbleEnabled == bubbleEnabled &&
            other.shakeEnabled == shakeEnabled &&
            other.hasWaitingDraft == hasWaitingDraft &&
            other.isPresented == isPresented);
  }

  @override
  int get hashCode =>
      Object.hash(bubbleEnabled, shakeEnabled, hasWaitingDraft, isPresented);

  @override
  String toString() {
    return 'FeedbackDuckState('
        'bubbleEnabled: $bubbleEnabled, '
        'shakeEnabled: $shakeEnabled, '
        'hasWaitingDraft: $hasWaitingDraft, '
        'isPresented: $isPresented)';
  }
}
