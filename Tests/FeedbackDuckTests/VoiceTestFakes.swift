@preconcurrency import AVFoundation
@testable import FeedbackDuck
import Foundation

@MainActor
final class FakeAudioSessionController: FeedbackDuckAudioSessionControlling {
    var hasMicrophoneUsageDescription = true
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

final class FakeAudioSessionBacking: FeedbackDuckAudioSessionBacking {
    struct CategoryCall: Equatable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions
    }

    var category: AVAudioSession.Category
    var mode: AVAudioSession.Mode
    var categoryOptions: AVAudioSession.CategoryOptions
    var isOtherAudioPlaying: Bool
    var setActiveError: (any Error)?
    private(set) var setCategoryCalls: [CategoryCall] = []
    private(set) var setActiveCalls: [(Bool, AVAudioSession.SetActiveOptions)] = []

    init(
        category: AVAudioSession.Category = .ambient,
        mode: AVAudioSession.Mode = .default,
        categoryOptions: AVAudioSession.CategoryOptions = [],
        isOtherAudioPlaying: Bool = false
    ) {
        self.category = category
        self.mode = mode
        self.categoryOptions = categoryOptions
        self.isOtherAudioPlaying = isOtherAudioPlaying
    }

    func setCategory(
        _ category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions
    ) throws {
        setCategoryCalls.append(CategoryCall(category: category, mode: mode, options: options))
        self.category = category
        self.mode = mode
        categoryOptions = options
    }

    func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
        setActiveCalls.append((active, options))
        if active, let setActiveError {
            throw setActiveError
        }
    }
}

final class FakeRecordingEngine: FeedbackDuckRecordingEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var tapHandler: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private(set) var prepareCount = 0
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var onLifecycleEvent: (@Sendable (String) -> Void)?

    func prepareFormat() throws -> AVAudioFormat {
        lock.withLock { prepareCount += 1 }
        onLifecycleEvent?("engine.prepare")
        return AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    }

    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws -> AVAudioFormat {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        lock.withLock {
            startCount += 1
            tapHandler = onBuffer
        }
        onLifecycleEvent?("engine.start")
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
    var overrideDurationMs: Int?
    var onLifecycleEvent: (@Sendable (String) -> Void)?

    func open(url _: URL, inputFormat _: AVAudioFormat) throws {
        lock.withLock { openCount += 1 }
        onLifecycleEvent?("writer.open")
    }

    func write(_: AVAudioPCMBuffer) {
        lock.withLock { writtenBuffers += 1 }
    }

    func finish() async throws -> AudioWriterResult {
        lock.withLock {
            finishCount += 1
            return AudioWriterResult(data: outputData, durationMs: overrideDurationMs)
        }
    }

    func cancel() {
        lock.withLock { cancelCount += 1 }
    }
}

final class FakeTranscriber: Transcriber, @unchecked Sendable {
    struct StartCallbacks: Sendable {
        let onAssetState: @Sendable (TranscriberAssetState) -> Void
        let onTranscript: @Sendable (TranscriptSegment) -> Void
    }

    private let lock = NSLock()
    var permissionResult = true
    var localeSupported = true
    var shouldStart = true
    var suspendNextStart = false
    var hangFinish = false
    private(set) var permissionCalls = 0
    private(set) var startCalls = 0
    private(set) var fedBufferCount = 0
    private(set) var finishCalls = 0
    private(set) var cancelCalls = 0
    private var assetCallback: (@Sendable (TranscriberAssetState) -> Void)?
    private var transcriptCallback: (@Sendable (TranscriptSegment) -> Void)?
    private var startHistory: [StartCallbacks] = []
    private var pendingStartContinuations: [CheckedContinuation<Bool, Never>] = []
    private var pendingFinishContinuations: [CheckedContinuation<Void, Never>] = []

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
        let shouldSuspend = lock.withLock { () -> Bool in
            startCalls += 1
            assetCallback = onAssetState
            transcriptCallback = onTranscript
            startHistory.append(StartCallbacks(onAssetState: onAssetState, onTranscript: onTranscript))
            if suspendNextStart {
                suspendNextStart = false
                return true
            }
            return false
        }
        if shouldSuspend {
            return await withCheckedContinuation { continuation in
                lock.withLock {
                    pendingStartContinuations.append(continuation)
                }
            }
        }
        onAssetState(shouldStart ? .ready : .unavailable)
        return shouldStart
    }

    func resumeSuspendedStart(at index: Int = 0, returning result: Bool) {
        let continuation = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            guard index < pendingStartContinuations.count else { return nil }
            return pendingStartContinuations.remove(at: index)
        }
        continuation?.resume(returning: result)
    }

    func emitAssetState(_ state: TranscriberAssetState, forStartIndex index: Int? = nil) {
        let callback = lock.withLock { () -> (@Sendable (TranscriberAssetState) -> Void)? in
            if let index, index < startHistory.count {
                return startHistory[index].onAssetState
            }
            return assetCallback
        }
        callback?(state)
    }

    func emitTranscript(finalized: String, volatile: String, forStartIndex index: Int? = nil) {
        let callback = lock.withLock { () -> (@Sendable (TranscriptSegment) -> Void)? in
            if let index, index < startHistory.count {
                return startHistory[index].onTranscript
            }
            return transcriptCallback
        }
        callback?(TranscriptSegment(finalizedText: finalized, volatileText: volatile))
    }

    func feed(_: AVAudioPCMBuffer) {
        lock.withLock { fedBufferCount += 1 }
    }

    func finish() async {
        let shouldHang = lock.withLock { () -> Bool in
            finishCalls += 1
            return hangFinish
        }
        if shouldHang {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    pendingFinishContinuations.append(continuation)
                }
            }
        }
    }

    func releaseHungFinish() {
        let continuations = lock.withLock {
            let current = pendingFinishContinuations
            pendingFinishContinuations.removeAll()
            return current
        }
        for continuation in continuations {
            continuation.resume()
        }
    }

    func cancel() async {
        lock.withLock { cancelCalls += 1 }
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
    timeout: Duration = .seconds(10),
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
