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

/// No-op transcriber used below iOS 26 or when Speech is unavailable.
struct AudioOnlyTranscriber: Transcriber {
    func requestPermissionIfNeeded() async -> Bool {
        true
    }

    func isLocaleSupported() async -> Bool {
        false
    }

    func start(
        tapFormat _: AVAudioFormat?,
        onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void,
        onTranscript _: @escaping @Sendable (TranscriptSegment) -> Void
    ) async -> Bool {
        onAssetState(.unavailable)
        return false
    }

    func feed(_: AVAudioPCMBuffer) {}
    func finish() async {}
    func cancel() async {}
}

#if canImport(Speech)
    @available(iOS 26, *)
    final class SpeechAnalyzerTranscriber: Transcriber, @unchecked Sendable {
        private struct ActiveSession {
            let bridge: AnalyzerInputBridge?
            let analyzer: SpeechAnalyzer?
            let resultsTask: Task<Void, Never>?
            let downloadTask: Task<Bool, Never>?
        }

        private let stateLock = NSLock()
        private var inputBridge: AnalyzerInputBridge?
        private var analyzer: SpeechAnalyzer?
        private var resultsTask: Task<Void, Never>?
        private var downloadTask: Task<Bool, Never>?
        private var isCancelled = false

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
            resetCancellationFlag()

            guard
                let module = await resolvedModule(onAssetState: onAssetState),
                !currentIsCancelled()
            else {
                return false
            }
            onAssetState(.ready)

            return await prepareAndStartAnalyzer(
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
            let active = takeActiveSession()
            active.downloadTask?.cancel()
            active.bridge?.finish()
            if let analyzer = active.analyzer {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
            }
            await active.resultsTask?.value
        }

        func cancel() async {
            markCancelled()
            let active = takeActiveSession()
            active.downloadTask?.cancel()
            active.bridge?.finish()
            if let analyzer = active.analyzer {
                await analyzer.cancelAndFinishNow()
            }
            active.resultsTask?.cancel()
        }

        private func resolvedModule(
            onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void
        ) async -> SpeechTranscriber? {
            guard SpeechTranscriber.isAvailable,
                  let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
            else {
                onAssetState(.unavailable)
                return nil
            }
            let module = SpeechTranscriber(locale: supportedLocale, preset: .progressiveTranscription)
            let assetStatus = await AssetInventory.status(forModules: [module])
            guard assetStatus != .unsupported else {
                onAssetState(.unavailable)
                return nil
            }
            if assetStatus == .supported || assetStatus == .downloading {
                let installed = await installAssetsIfNeeded(module: module, onAssetState: onAssetState)
                guard installed, !currentIsCancelled() else {
                    onAssetState(.unavailable)
                    return nil
                }
            }
            return module
        }

        private func prepareAndStartAnalyzer(
            module: SpeechTranscriber,
            tapFormat: AVAudioFormat?,
            onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
        ) async -> Bool {
            let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [module],
                considering: tapFormat
            )
            let bridge = AnalyzerInputBridge(sourceFormat: tapFormat, targetFormat: analyzerFormat)
            let speechAnalyzer = SpeechAnalyzer(modules: [module])

            do {
                try await speechAnalyzer.prepareToAnalyze(in: analyzerFormat)
                try await speechAnalyzer.start(inputSequence: bridge.stream)
            } catch {
                bridge.finish()
                return false
            }

            guard !currentIsCancelled() else {
                bridge.finish()
                await speechAnalyzer.cancelAndFinishNow()
                return false
            }

            let consumer = makeResultsConsumer(module: module, onTranscript: onTranscript)
            storeActiveSession(bridge: bridge, analyzer: speechAnalyzer, resultsTask: consumer)
            return true
        }

        private func makeResultsConsumer(
            module: SpeechTranscriber,
            onTranscript: @escaping @Sendable (TranscriptSegment) -> Void
        ) -> Task<Void, Never> {
            Task {
                var finalizedText = ""
                do {
                    for try await result in module.results {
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

        private func installAssetsIfNeeded(
            module: SpeechTranscriber,
            onAssetState: @escaping @Sendable (TranscriberAssetState) -> Void
        ) async -> Bool {
            onAssetState(.downloading(nil))
            do {
                guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
                    return true
                }
                let progressTask = Task {
                    while !Task.isCancelled {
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
                stateLock.withLock { downloadTask = installTask }
                defer {
                    progressTask.cancel()
                    stateLock.withLock { downloadTask = nil }
                }
                return await installTask.value
            } catch {
                return false
            }
        }

        private func resetCancellationFlag() {
            stateLock.withLock { isCancelled = false }
        }

        private func markCancelled() {
            stateLock.withLock { isCancelled = true }
        }

        private func currentIsCancelled() -> Bool {
            stateLock.withLock { isCancelled }
        }

        private func storeActiveSession(
            bridge: AnalyzerInputBridge,
            analyzer: SpeechAnalyzer,
            resultsTask: Task<Void, Never>
        ) {
            stateLock.withLock {
                inputBridge = bridge
                self.analyzer = analyzer
                self.resultsTask = resultsTask
            }
        }

        private func takeActiveSession() -> ActiveSession {
            stateLock.withLock {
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

    @available(iOS 26, *)
    private final class AnalyzerInputBridge: @unchecked Sendable {
        let stream: AsyncStream<AnalyzerInput>
        private let continuation: AsyncStream<AnalyzerInput>.Continuation
        private let lock = NSLock()
        private var converter: AVAudioConverter?
        private var targetFormat: AVAudioFormat?
        private var isClosed = false

        init(sourceFormat: AVAudioFormat?, targetFormat: AVAudioFormat?) {
            var capturedContinuation: AsyncStream<AnalyzerInput>.Continuation!
            stream = AsyncStream<AnalyzerInput> { continuation in
                capturedContinuation = continuation
            }
            continuation = capturedContinuation
            self.targetFormat = targetFormat
            if let sourceFormat, let targetFormat, sourceFormat != targetFormat {
                converter = AVAudioConverter(from: sourceFormat, to: targetFormat)
            }
        }

        func yield(_ buffer: AVAudioPCMBuffer) {
            let copied: AVAudioPCMBuffer? = lock.withLock {
                guard !isClosed else { return nil }
                return Self.copyOrConvert(buffer: buffer, targetFormat: targetFormat, converter: &converter)
            }
            if let copied {
                continuation.yield(AnalyzerInput(buffer: copied))
            }
        }

        func finish() {
            lock.withLock {
                guard !isClosed else { return }
                isClosed = true
            }
            continuation.finish()
        }

        private static func copyOrConvert(
            buffer: AVAudioPCMBuffer,
            targetFormat: AVAudioFormat?,
            converter: inout AVAudioConverter?
        ) -> AVAudioPCMBuffer? {
            guard buffer.frameLength > 0 else { return nil }
            let outputFormat = targetFormat ?? buffer.format
            if buffer.format == outputFormat {
                return AudioBufferCopy.copyPCMBuffer(buffer)
            }
            if converter == nil || converter?.inputFormat != buffer.format || converter?.outputFormat != outputFormat {
                converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            }
            guard let converter else { return nil }
            let ratio = outputFormat.sampleRate / max(1, buffer.format.sampleRate)
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
                return nil
            }
            var error: NSError?
            var provided = false
            let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, error == nil, outBuffer.frameLength > 0 else {
                return nil
            }
            return outBuffer
        }
    }
#endif
