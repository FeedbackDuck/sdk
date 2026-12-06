import AVFoundation
import Foundation
#if canImport(Speech)
    import Speech
#endif

enum TranscriberAssetState: Sendable, Equatable {
    case idle
    case downloading(Double?)
    case ready
    case unavailable
}

struct TranscriptSegment: Sendable, Equatable {
    let finalizedText: String
    let volatileText: String

    var combinedText: String {
        FeedbackDuckTranscriptMerger.joinSegments(finalized: finalizedText, volatile: volatileText)
    }
}

/// Abstracts live on-device speech transcription so iOS 26+ uses `SpeechAnalyzer`
/// and older OS versions or unsupported locales fall back to audio-only recording.
protocol Transcriber: Sendable {
    func requestPermissionIfNeeded() async -> Bool
    func isLocaleSupported() async -> Bool
    func start(
        tapFormat: AVAudioFormat?,
        onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void,
        onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
    ) async -> Bool
    func feed(_ buffer: AVAudioPCMBuffer)
    func finish() async
    func cancel() async
}

enum FeedbackDuckTranscriberFactory {
    static func makeDefault() -> any Transcriber {
        #if canImport(Speech)
            if #available(iOS 26, *) {
                return SpeechAnalyzerTranscriber()
            }
        #endif
        return AudioOnlyTranscriber()
    }
}

#if canImport(Speech)
    @available(iOS 26, *)
    final class SpeechAnalyzerTranscriber: Transcriber, @unchecked Sendable {
        fileprivate struct ActiveSession {
            let bridge: AnalyzerInputBridge?
            let analyzer: SpeechAnalyzer?
            let resultsTask: Task<Void, Never>?
            let downloadTask: Task<Bool, Never>?
        }

        private let stateLock = NSLock()
        private var currentGeneration: UInt64 = 0
        private var inputBridge: AnalyzerInputBridge?
        private var analyzer: SpeechAnalyzer?
        private var resultsTask: Task<Void, Never>?
        private var downloadTask: Task<Bool, Never>?

        func requestPermissionIfNeeded() async -> Bool {
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized:
                return true
            case .denied, .restricted:
                return false
            case .notDetermined:
                let key = "NSSpeechRecognitionUsageDescription"
                guard Bundle.main.object(forInfoDictionaryKey: key) != nil else {
                    return false
                }
                return await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { status in
                        continuation.resume(returning: status == .authorized)
                    }
                }
            @unknown default:
                return false
            }
        }

        func isLocaleSupported() async -> Bool {
            guard SpeechTranscriber.isAvailable else { return false }
            return await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) != nil
        }

        func start(
            tapFormat: AVAudioFormat?,
            onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void,
            onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
        ) async -> Bool {
            let (token, stale) = beginNewGeneration()
            cleanupStaleSession(stale)

            guard
                let module = await resolvedModule(token: token, onAssetState: onAssetState),
                isCurrentToken(token)
            else {
                return false
            }
            onAssetState(.ready)

            return await prepareAndStartAnalyzer(
                token: token,
                module: module,
                tapFormat: tapFormat,
                onTranscript: onTranscript
            )
        }

        func feed(_ buffer: AVAudioPCMBuffer) {
            let bridge = stateLock.withLock { inputBridge }
            bridge?.yield(buffer)
        }

        func finish() async {
            let active = invalidateAndTakeActiveSession()
            active.downloadTask?.cancel()
            active.bridge?.finish(immediately: false)
            await withTaskCancellationHandler {
                if let analyzer = active.analyzer {
                    try? await analyzer.finalizeAndFinishThroughEndOfInput()
                }
                await active.resultsTask?.value
            } onCancel: {
                active.resultsTask?.cancel()
                if let analyzer = active.analyzer {
                    Task {
                        await analyzer.cancelAndFinishNow()
                    }
                }
            }
        }

        func cancel() async {
            let active = invalidateAndTakeActiveSession()
            active.downloadTask?.cancel()
            active.bridge?.finish(immediately: true)
            if let analyzer = active.analyzer {
                await analyzer.cancelAndFinishNow()
            }
            active.resultsTask?.cancel()
        }
    }

    @available(iOS 26, *)
    private extension SpeechAnalyzerTranscriber {
        func resolvedModule(
            token: UInt64,
            onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void
        ) async -> SpeechTranscriber? {
            guard isCurrentToken(token) else { return nil }
            guard SpeechTranscriber.isAvailable,
                  let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
            else {
                if isCurrentToken(token) {
                    onAssetState(.unavailable)
                }
                return nil
            }
            guard isCurrentToken(token) else { return nil }
            let module = SpeechTranscriber(locale: supportedLocale, preset: .progressiveTranscription)
            let assetStatus = await AssetInventory.status(forModules: [module])
            guard isCurrentToken(token) else { return nil }
            guard assetStatus != .unsupported else {
                onAssetState(.unavailable)
                return nil
            }
            if assetStatus == .supported || assetStatus == .downloading {
                let installed = await installAssetsIfNeeded(
                    token: token,
                    module: module,
                    onAssetState: onAssetState
                )
                guard installed, isCurrentToken(token) else {
                    if isCurrentToken(token) {
                        onAssetState(.unavailable)
                    }
                    return nil
                }
            }
            return module
        }

        func prepareAndStartAnalyzer(
            token: UInt64,
            module: SpeechTranscriber,
            tapFormat: AVAudioFormat?,
            onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
        ) async -> Bool {
            let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [module],
                considering: tapFormat
            )
            guard isCurrentToken(token) else { return false }

            let bridge = AnalyzerInputBridge(sourceFormat: tapFormat, targetFormat: analyzerFormat)
            let speechAnalyzer = SpeechAnalyzer(modules: [module])

            do {
                try await speechAnalyzer.prepareToAnalyze(in: analyzerFormat)
                guard isCurrentToken(token) else {
                    bridge.finish(immediately: true)
                    await speechAnalyzer.cancelAndFinishNow()
                    return false
                }
                try await speechAnalyzer.start(inputSequence: bridge.stream)
            } catch {
                bridge.finish(immediately: true)
                return false
            }

            guard isCurrentToken(token) else {
                bridge.finish(immediately: true)
                await speechAnalyzer.cancelAndFinishNow()
                return false
            }

            let consumer = makeResultsConsumer(token: token, module: module, onTranscript: onTranscript)
            let stored = storeActiveSessionIfCurrent(
                token: token,
                bridge: bridge,
                analyzer: speechAnalyzer,
                resultsTask: consumer
            )
            guard stored else {
                consumer.cancel()
                bridge.finish(immediately: true)
                await speechAnalyzer.cancelAndFinishNow()
                return false
            }
            return true
        }

        func makeResultsConsumer(
            token: UInt64,
            module: SpeechTranscriber,
            onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
        ) -> Task<Void, Never> {
            Task {
                var finalizedText = ""
                do {
                    for try await result in module.results {
                        guard !Task.isCancelled, isCurrentToken(token) else { break }
                        let text = String(result.text.characters)
                        if result.isFinal {
                            finalizedText = FeedbackDuckTranscriptMerger.appendFinalized(text, to: finalizedText)
                            onTranscript(TranscriptSegment(finalizedText: finalizedText, volatileText: ""))
                        } else {
                            onTranscript(TranscriptSegment(finalizedText: finalizedText, volatileText: text))
                        }
                    }
                } catch {
                    // Stop quietly; recorded audio remains intact.
                }
            }
        }

        func installAssetsIfNeeded(
            token: UInt64,
            module: SpeechTranscriber,
            onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void
        ) async -> Bool {
            guard isCurrentToken(token) else { return false }
            onAssetState(.downloading(nil))
            do {
                guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
                    return true
                }
                guard isCurrentToken(token) else { return false }
                let progressTask = Task {
                    while !Task.isCancelled, isCurrentToken(token) {
                        onAssetState(.downloading(request.progress.fractionCompleted))
                        try? await Task.sleep(for: .milliseconds(150))
                    }
                }
                let installTask = Task<Bool, Never> {
                    do {
                        try await request.downloadAndInstall()
                        return true
                    } catch {
                        return false
                    }
                }
                let stored = stateLock.withLock { () -> Bool in
                    guard currentGeneration == token else { return false }
                    downloadTask = installTask
                    return true
                }
                guard stored else {
                    installTask.cancel()
                    progressTask.cancel()
                    return false
                }
                defer {
                    progressTask.cancel()
                    stateLock.withLock {
                        if currentGeneration == token {
                            downloadTask = nil
                        }
                    }
                }
                return await installTask.value
            } catch {
                return false
            }
        }

        func beginNewGeneration() -> (token: UInt64, stale: ActiveSession) {
            stateLock.withLock {
                currentGeneration &+= 1
                let stale = ActiveSession(
                    bridge: inputBridge,
                    analyzer: analyzer,
                    resultsTask: resultsTask,
                    downloadTask: downloadTask
                )
                inputBridge = nil
                analyzer = nil
                resultsTask = nil
                downloadTask = nil
                return (currentGeneration, stale)
            }
        }

        func cleanupStaleSession(_ stale: ActiveSession) {
            stale.downloadTask?.cancel()
            stale.bridge?.finish(immediately: true)
            stale.resultsTask?.cancel()
            if let staleAnalyzer = stale.analyzer {
                Task {
                    await staleAnalyzer.cancelAndFinishNow()
                }
            }
        }

        func isCurrentToken(_ token: UInt64) -> Bool {
            stateLock.withLock { currentGeneration == token }
        }

        func storeActiveSessionIfCurrent(
            token: UInt64,
            bridge: AnalyzerInputBridge,
            analyzer: SpeechAnalyzer,
            resultsTask: Task<Void, Never>
        ) -> Bool {
            stateLock.withLock {
                guard currentGeneration == token else { return false }
                inputBridge = bridge
                self.analyzer = analyzer
                self.resultsTask = resultsTask
                return true
            }
        }

        func invalidateAndTakeActiveSession() -> ActiveSession {
            stateLock.withLock {
                currentGeneration &+= 1
                let result = ActiveSession(
                    bridge: inputBridge,
                    analyzer: analyzer,
                    resultsTask: resultsTask,
                    downloadTask: downloadTask
                )
                inputBridge = nil
                analyzer = nil
                resultsTask = nil
                downloadTask = nil
                return result
            }
        }
    }
#endif
