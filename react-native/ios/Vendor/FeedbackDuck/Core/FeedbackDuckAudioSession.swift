import AVFoundation
import Foundation

/// Captures the host audio session state so the SDK always restores it after recording or playback.
struct AudioSessionSnapshot: Sendable, Equatable {
    let categoryRawValue: String
    let modeRawValue: String
    let optionsRawValue: UInt
    let wasOtherAudioPlaying: Bool
    let didActivateSession: Bool

    init(
        category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions,
        wasOtherAudioPlaying: Bool = false,
        didActivateSession: Bool = false
    ) {
        categoryRawValue = category.rawValue
        modeRawValue = mode.rawValue
        optionsRawValue = options.rawValue
        self.wasOtherAudioPlaying = wasOtherAudioPlaying
        self.didActivateSession = didActivateSession
    }

    var category: AVAudioSession.Category {
        AVAudioSession.Category(rawValue: categoryRawValue)
    }

    var mode: AVAudioSession.Mode {
        AVAudioSession.Mode(rawValue: modeRawValue)
    }

    var options: AVAudioSession.CategoryOptions {
        AVAudioSession.CategoryOptions(rawValue: optionsRawValue)
    }

    var hostHadActiveSession: Bool {
        switch category {
        case .playback, .record, .playAndRecord, .multiRoute:
            true
        default:
            false
        }
    }

    func activatingSession() -> AudioSessionSnapshot {
        AudioSessionSnapshot(
            category: category,
            mode: mode,
            options: options,
            wasOtherAudioPlaying: wasOtherAudioPlaying,
            didActivateSession: true
        )
    }
}

enum AudioSessionInterruptionEvent: Sendable, Equatable {
    case interruptionBegan
    case routeUnavailable
}

protocol FeedbackDuckAudioSessionBacking: AnyObject {
    var category: AVAudioSession.Category { get }
    var mode: AVAudioSession.Mode { get }
    var categoryOptions: AVAudioSession.CategoryOptions { get }
    var isOtherAudioPlaying: Bool { get }
    func setCategory(
        _ category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
}

extension AVAudioSession: FeedbackDuckAudioSessionBacking {}

@MainActor
protocol FeedbackDuckAudioSessionControlling: AnyObject {
    var hasMicrophoneUsageDescription: Bool { get }
    func currentRecordPermission() -> AVAudioApplication.recordPermission
    func requestRecordPermission() async -> Bool
    func beginRecordingSession() throws -> AudioSessionSnapshot
    func beginVideoRecordingSession() throws -> AudioSessionSnapshot
    func beginPlaybackSession() throws -> AudioSessionSnapshot
    func restoreSession(_ snapshot: AudioSessionSnapshot)
    func startObservingEvents(onEvent: @escaping @MainActor (AudioSessionInterruptionEvent) -> Void) -> AnyObject?
    func stopObservingEvents(_ token: AnyObject?)
}

extension FeedbackDuckAudioSessionControlling {
    var hasMicrophoneUsageDescription: Bool {
        true
    }

    func beginVideoRecordingSession() throws -> AudioSessionSnapshot {
        try beginRecordingSession()
    }
}

@MainActor
final class AVAudioSessionController: FeedbackDuckAudioSessionControlling {
    private let session: any FeedbackDuckAudioSessionBacking
    private let notificationCenter: NotificationCenter

    convenience init(
        session: AVAudioSession = .sharedInstance(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.init(backing: session, notificationCenter: notificationCenter)
    }

    init(
        backing: any FeedbackDuckAudioSessionBacking,
        notificationCenter: NotificationCenter = .default
    ) {
        session = backing
        self.notificationCenter = notificationCenter
    }

    var hasMicrophoneUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
    }

    func currentRecordPermission() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    func requestRecordPermission() async -> Bool {
        switch currentRecordPermission() {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            guard hasMicrophoneUsageDescription else {
                return false
            }
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }

    func beginRecordingSession() throws -> AudioSessionSnapshot {
        try activateSession(category: .record)
    }

    /// Uses `.playAndRecord` with `.defaultToSpeaker` and `.mixWithOthers` so screen video
    /// narration never silences the host app's own playback during bug repros.
    func beginVideoRecordingSession() throws -> AudioSessionSnapshot {
        try activateSession(
            category: .playAndRecord,
            options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP]
        )
    }

    func beginPlaybackSession() throws -> AudioSessionSnapshot {
        try activateSession(category: .playback)
    }

    func restoreSession(_ snapshot: AudioSessionSnapshot) {
        try? session.setCategory(snapshot.category, mode: snapshot.mode, options: snapshot.options)
        if snapshot.didActivateSession, !snapshot.hostHadActiveSession {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func startObservingEvents(
        onEvent: @escaping @MainActor (AudioSessionInterruptionEvent) -> Void
    ) -> AnyObject? {
        let observer = SessionObserverToken(
            session: session,
            notificationCenter: notificationCenter,
            onEvent: onEvent
        )
        observer.start()
        return observer
    }

    func stopObservingEvents(_ token: AnyObject?) {
        (token as? SessionObserverToken)?.stop()
    }

    private func activateSession(
        category: AVAudioSession.Category,
        options: AVAudioSession.CategoryOptions = []
    ) throws -> AudioSessionSnapshot {
        let snapshot = currentSnapshot()
        do {
            try session.setCategory(category, mode: .default, options: options)
            try session.setActive(true, options: [])
            return snapshot.activatingSession()
        } catch {
            restoreSession(snapshot)
            throw error
        }
    }

    private func currentSnapshot() -> AudioSessionSnapshot {
        AudioSessionSnapshot(
            category: session.category,
            mode: session.mode,
            options: session.categoryOptions,
            wasOtherAudioPlaying: session.isOtherAudioPlaying,
            didActivateSession: false
        )
    }
}

@MainActor
private final class SessionObserverToken {
    private let session: any FeedbackDuckAudioSessionBacking
    private let notificationCenter: NotificationCenter
    private let onEvent: @MainActor (AudioSessionInterruptionEvent) -> Void
    private var tokens: [NSObjectProtocol] = []

    init(
        session: any FeedbackDuckAudioSessionBacking,
        notificationCenter: NotificationCenter,
        onEvent: @escaping @MainActor (AudioSessionInterruptionEvent) -> Void
    ) {
        self.session = session
        self.notificationCenter = notificationCenter
        self.onEvent = onEvent
    }

    func start() {
        let interruptionToken = notificationCenter.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let interruptionType = rawType.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            guard interruptionType == .began else { return }
            Task { @MainActor [weak self] in
                self?.onEvent(.interruptionBegan)
            }
        }

        let routeToken = notificationCenter.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = rawReason.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory else {
                return
            }
            Task { @MainActor [weak self] in
                self?.onEvent(.routeUnavailable)
            }
        }

        tokens = [interruptionToken, routeToken]
    }

    func stop() {
        for token in tokens {
            notificationCenter.removeObserver(token)
        }
        tokens.removeAll()
    }
}
