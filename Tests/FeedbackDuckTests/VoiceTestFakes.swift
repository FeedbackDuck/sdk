@preconcurrency import AVFoundation
@testable import FeedbackDuck
import Foundation

@MainActor
final class FakeAudioSessionController: FeedbackDuckAudioSessionControlling {
    var permission: AVAudioApplication.recordPermission = .granted
    var requestedPermissionResult = true
    var requestPermissionCalls = 0
    var activeSnapshot: AudioSessionSnapshot
    var beginRecordingCalls = 0
    var beginPlaybackCalls = 0
    var restoreCalls: [AudioSessionSnapshot] = []
    private var eventHandler: (@MainActor (AudioSessionInterruptionEvent) -> Void)?

    init(
        initialCategory: AVAudioSession.Category = .ambient,
        initialMode: AVAudioSession.Mode = .moviePlayback,
        initialOptions: AVAudioSession.CategoryOptions = [.mixWithOthers]
    ) {
        activeSnapshot = AudioSessionSnapshot(
            category: initialCategory,
            mode: initialMode,
            options: initialOptions
        )
    }

    func currentRecordPermission() -> AVAudioApplication.recordPermission {
        permission
    }

    func requestRecordPermission() async -> Bool {
        requestPermissionCalls += 1
        return requestedPermissionResult
    }

    func beginRecordingSession() throws -> AudioSessionSnapshot {
        beginRecordingCalls += 1
        let previous = activeSnapshot
        activeSnapshot = AudioSessionSnapshot(category: .record, mode: .default, options: [])
        return previous
    }

    func beginPlaybackSession() throws -> AudioSessionSnapshot {
        beginPlaybackCalls += 1
        let previous = activeSnapshot
        activeSnapshot = AudioSessionSnapshot(category: .playback, mode: .default, options: [])
        return previous
    }

    func restoreSession(_ snapshot: AudioSessionSnapshot) {
        restoreCalls.append(snapshot)
        activeSnapshot = snapshot
    }

    func startObservingEvents(
        onEvent: @escaping @MainActor (AudioSessionInterruptionEvent) -> Void
    ) -> AnyObject? {
        eventHandler = onEvent
        return NSObject()
    }

    func stopObservingEvents(_: AnyObject?) {
        eventHandler = nil
    }

    func emit(_ event: AudioSessionInterruptionEvent) {
        eventHandler?(event)
    }
}

final class FakeRecordingEngine: FeedbackDuckRecordingEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var tapHandler: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private(set) var startCount = 0
    private(set) var stopCount = 0

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        lock.withLock {
            startCount += 1
            tapHandler = onBuffer
        }
        return format
    }

    func stop() {
        lock.withLock {
            stopCount += 1
            tapHandler = nil
        }
    }

    func emitSyntheticBuffer() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512) else { return }
        buffer.frameLength = 512
        let handler = lock.withLock { tapHandler }
        handler?(buffer)
    }
}

final class FakeAudioWriter: FeedbackDuckAudioWriting, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var openCount = 0
    private(set) var writtenBuffers = 0
    private(set) var finishCount = 0
    private(set) var cancelCount = 0
    var outputData = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])

    func open(url _: URL, inputFormat _: AVAudioFormat) throws {
        lock.withLock { openCount += 1 }
    }

    func write(_: AVAudioPCMBuffer) {
        lock.withLock { writtenBuffers += 1 }
    }

    func finish() async throws -> Data {
        lock.withLock {
            finishCount += 1
            return outputData
        }
    }

    func cancel() {
        lock.withLock { cancelCount += 1 }
    }
}

final class FakeTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    var permissionResult = true
    var localeSupported = true
    var shouldStart = true
    private(set) var permissionCalls = 0
    private(set) var fedBufferCount = 0
    private(set) var finishCalls = 0
    private(set) var cancelCalls = 0
    private var assetCallback: (@Sendable (TranscriberAssetState) -> Void)?
    private var transcriptCallback: (@Sendable (TranscriptSegment) -> Void)?

    func requestPermissionIfNeeded() async -> Bool {
        lock.withLock { permissionCalls += 1 }
        return permissionResult
    }

    func isLocaleSupported() async -> Bool {
        localeSupported
    }

    func start(
        tapFormat _: AVAudioFormat?,
        onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void,
        onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
    ) async -> Bool {
        lock.withLock {
            assetCallback = onAssetState
            transcriptCallback = onTranscript
        }
        onAssetState(shouldStart ? .ready : .unavailable)
        return shouldStart
    }

    func feed(_: AVAudioPCMBuffer) {
        lock.withLock { fedBufferCount += 1 }
    }

    func finish() async {
        lock.withLock { finishCalls += 1 }
    }

    func cancel() async {
        lock.withLock { cancelCalls += 1 }
    }

    func emitAssetState(_ state: TranscriberAssetState) {
        let callback = lock.withLock { assetCallback }
        callback?(state)
    }

    func emitTranscript(finalized: String, volatile: String) {
        let callback = lock.withLock { transcriptCallback }
        callback?(TranscriptSegment(finalizedText: finalized, volatileText: volatile))
    }
}

@MainActor
final class FakeHapticPlayer: FeedbackDuckVoiceHapticPlaying {
    private(set) var softImpactCount = 0

    func playSoftImpact() {
        softImpactCount += 1
    }
}

@MainActor
final class FakeRecorderTimer: VoiceRecorderTimerControlling {
    private var tickHandler: (@MainActor () -> Void)?
    private(set) var isRunning = false

    func start(interval _: TimeInterval, onTick: @escaping @MainActor () -> Void) {
        tickHandler = onTick
        isRunning = true
    }

    func stop() {
        isRunning = false
        tickHandler = nil
    }

    func fireTick() {
        tickHandler?()
    }
}

final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 100.0

    var now: TimeInterval {
        lock.withLock { seconds }
    }

    func advance(by delta: TimeInterval) {
        lock.withLock { seconds += delta }
    }
}

@MainActor
final class FakePlaybackEngine: FeedbackDuckAudioPlaybackEngine {
    private(set) var playCount = 0
    private(set) var stopCount = 0
    private var onFinish: (@MainActor () -> Void)?

    func play(data _: Data, onFinish: @escaping @MainActor () -> Void) throws {
        playCount += 1
        self.onFinish = onFinish
    }

    func stop() {
        stopCount += 1
        onFinish = nil
    }

    func simulateCompletion() {
        let callback = onFinish
        onFinish = nil
        callback?()
    }
}

@MainActor
func waitUntil(
    timeout: Duration = .seconds(2),
    condition: @MainActor () -> Bool
) async -> Bool {
    if condition() {
        return true
    }
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= deadline {
            return false
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}
