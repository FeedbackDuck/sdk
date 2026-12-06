import AVFoundation
import Foundation

/// Captures the host audio session state so the SDK always restores it after recording or playback.
struct AudioSessionSnapshot: Sendable, Equatable {
    let categoryRawValue: String
    let modeRawValue: String
    let optionsRawValue: UInt

    init(
        category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions
    ) {
        categoryRawValue = category.rawValue
        modeRawValue = mode.rawValue
        optionsRawValue = options.rawValue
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
}

enum AudioSessionInterruptionEvent: Sendable, Equatable {
    case interruptionBegan
    case routeUnavailable
}

@MainActor
protocol FeedbackDuckAudioSessionControlling: AnyObject {
    func currentRecordPermission() -> AVAudioApplication.recordPermission
    func requestRecordPermission() async -> Bool
    func beginRecordingSession() throws -> AudioSessionSnapshot
    func beginPlaybackSession() throws -> AudioSessionSnapshot
    func restoreSession(_ snapshot: AudioSessionSnapshot)
    func startObservingEvents(onEvent: @escaping @MainActor (AudioSessionInterruptionEvent) -> Void) -> AnyObject?
    func stopObservingEvents(_ token: AnyObject?)
}

@MainActor
final class AVAudioSessionController: FeedbackDuckAudioSessionControlling {
    private let session: AVAudioSession
    private let notificationCenter: NotificationCenter

    init(session: AVAudioSession = .sharedInstance(), notificationCenter: NotificationCenter = .default) {
        self.session = session
        self.notificationCenter = notificationCenter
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
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                return false
            }
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }

    func beginRecordingSession() throws -> AudioSessionSnapshot {
        let snapshot = currentSnapshot()
        try session.setCategory(.record, mode: .default, options: [])
        try session.setActive(true, options: [])
        return snapshot
    }

    func beginPlaybackSession() throws -> AudioSessionSnapshot {
        let snapshot = currentSnapshot()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true, options: [])
        return snapshot
    }

    func restoreSession(_ snapshot: AudioSessionSnapshot) {
        try? session.setCategory(snapshot.category, mode: snapshot.mode, options: snapshot.options)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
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

    private func currentSnapshot() -> AudioSessionSnapshot {
        AudioSessionSnapshot(
            category: session.category,
            mode: session.mode,
            options: session.categoryOptions
        )
    }
}

@MainActor
private final class SessionObserverToken {
    private let session: AVAudioSession
    private let notificationCenter: NotificationCenter
    private let onEvent: @MainActor (AudioSessionInterruptionEvent) -> Void
    private var tokens: [NSObjectProtocol] = []

    init(
        session: AVAudioSession,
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
