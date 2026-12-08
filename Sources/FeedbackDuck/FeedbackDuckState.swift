import Foundation
import Observation

/// Observable state exposed by `FeedbackDuck.state`.
@MainActor
@Observable
public final class FeedbackDuckState {
    public internal(set) var bubbleEnabled: Bool
    public internal(set) var shakeEnabled: Bool
    public internal(set) var hasWaitingDraft: Bool
    public internal(set) var isPresented: Bool
    var isCapturingScreenshot: Bool
    var isRecordingVideo: Bool
    var configVersion: UInt64

    init(
        bubbleEnabled: Bool = false,
        shakeEnabled: Bool = false,
        hasWaitingDraft: Bool = false,
        isPresented: Bool = false,
        isCapturingScreenshot: Bool = false,
        isRecordingVideo: Bool = false,
        configVersion: UInt64 = 0
    ) {
        self.bubbleEnabled = bubbleEnabled
        self.shakeEnabled = shakeEnabled
        self.hasWaitingDraft = hasWaitingDraft
        self.isPresented = isPresented
        self.isCapturingScreenshot = isCapturingScreenshot
        self.isRecordingVideo = isRecordingVideo
        self.configVersion = configVersion
    }

    static func shouldShowBubble(state: FeedbackDuckState, isKeyboardVisible: Bool) -> Bool {
        _ = state.configVersion
        return state.bubbleEnabled
            && !state.isPresented
            && !state.isCapturingScreenshot
            && !state.isRecordingVideo
            && !isKeyboardVisible
    }

    static func shouldDetectShake(runtime: FeedbackDuckRuntime?, state: FeedbackDuckState) -> Bool {
        _ = state.configVersion
        return runtime != nil && state.shakeEnabled && !state.isPresented && !state.isRecordingVideo
    }
}

/// Pure resolver for trigger defaults across `off`, `beta`, `on`.
enum FeedbackDuckTriggerResolver {
    static func resolve(trigger: FeedbackDuckTrigger, userChoice: Bool?, isBeta: Bool) -> Bool {
        switch trigger {
        case .off:
            false
        case .beta:
            userChoice ?? isBeta
        case .on:
            userChoice ?? true
        }
    }
}

/// Which horizontal edge the floating bubble is snapped to.
enum BubbleEdge: String, Sendable, Equatable {
    case leading
    case trailing
}

/// Persisted bubble location.
struct BubblePosition: Sendable, Equatable {
    var edge: BubbleEdge
    var verticalFraction: Double

    static let `default` = BubblePosition(edge: .trailing, verticalFraction: 0.55)
}

/// UserDefaults persistence for toggles and bubble position (`feedbackDuck.*`).
struct FeedbackDuckPreferences: @unchecked Sendable {
    private enum Keys {
        static let bubbleEnabled = "feedbackDuck.bubbleEnabled"
        static let shakeEnabled = "feedbackDuck.shakeEnabled"
        static let bubbleEdge = "feedbackDuck.bubbleEdge"
        static let bubbleVerticalFraction = "feedbackDuck.bubbleVerticalFraction"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func bubbleUserChoice() -> Bool? {
        defaults.object(forKey: Keys.bubbleEnabled) as? Bool
    }

    func setBubbleUserChoice(_ value: Bool) {
        defaults.set(value, forKey: Keys.bubbleEnabled)
    }

    func shakeUserChoice() -> Bool? {
        defaults.object(forKey: Keys.shakeEnabled) as? Bool
    }

    func setShakeUserChoice(_ value: Bool) {
        defaults.set(value, forKey: Keys.shakeEnabled)
    }

    func bubblePosition() -> BubblePosition {
        let edgeRaw = defaults.string(forKey: Keys.bubbleEdge)
        let edge = edgeRaw.flatMap(BubbleEdge.init(rawValue:)) ?? .trailing
        let fraction = (defaults.object(forKey: Keys.bubbleVerticalFraction) as? Double) ?? 0.55
        let clamped = min(max(fraction, 0), 1)
        return BubblePosition(edge: edge, verticalFraction: clamped)
    }

    func setBubblePosition(_ position: BubblePosition) {
        defaults.set(position.edge.rawValue, forKey: Keys.bubbleEdge)
        defaults.set(min(max(position.verticalFraction, 0), 1), forKey: Keys.bubbleVerticalFraction)
    }
}
