@preconcurrency import AVFoundation
@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Voice Recorder & Playback Session", .serialized)
@MainActor
struct VoiceRecorderTests {
    @Test("Recorder feeds single tap to writer and transcriber, caps at 120s with haptic, and restores session")
    func recorderAutoStopAt120Seconds() async {
        let session = FakeAudioSessionController(
            initialCategory: .playback,
            initialMode: .spokenAudio,
            initialOptions: [.duckOthers]
        )
        let (engine, writer, transcriber) = (FakeRecordingEngine(), FakeAudioWriter(), FakeTranscriber())
        let (haptics, timer, clock) = (FakeHapticPlayer(), FakeRecorderTimer(), FakeClock())
        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in engine },
            writerFactory: { writer },
            transcriber: transcriber,
            haptics: haptics,
            timer: timer,
            now: { clock.now }
        )

        var elapsedValues: [Int] = []
        var stopResult: VoiceRecordingStopResult?
        let started = recorder.start(
            useTranscriber: true,
            onElapsedSeconds: { elapsedValues.append($0) },
            onAssetState: { _ in },
            onTranscript: { _ in },
            onAutoStop: { stopResult = $0 }
        )
        #expect(started)
        #expect(session.beginRecordingCalls == 1 && session.activeSnapshot.category == .record)

        let ready = await waitUntil { recorder.isTranscriberReady }
        #expect(ready)
        engine.emitSyntheticBuffer()
        engine.emitSyntheticBuffer()
        #expect(writer.writtenBuffers == 2 && transcriber.fedBufferCount == 2)

        clock.advance(by: 59.0)
        timer.fireTick()
        #expect(elapsedValues.last == 59 && haptics.softImpactCount == 0)

        clock.advance(by: 61.0)
        timer.fireTick()
        let stopped = await waitUntil { recorder.state == .idle && stopResult != nil }
        #expect(stopped)

        #expect(haptics.softImpactCount == 1 && recorder.state == .idle)
        #expect(engine.stopCount == 1 && writer.finishCount == 1 && transcriber.finishCalls == 1)
        #expect(session.restoreCalls.count == 1)
        #expect(session.activeSnapshot == AudioSessionSnapshot(
            category: .playback,
            mode: .spokenAudio,
            options: [.duckOthers]
        ))
        #expect(stopResult == .finished(m4aData: writer.outputData, durationMs: 120_000))
    }

    @Test("Recorder drops recordings under 1 second and restores audio session")
    func recorderDropsUnderOneSecond() async {
        let session = FakeAudioSessionController()
        let engine = FakeRecordingEngine()
        let writer = FakeAudioWriter()
        let clock = FakeClock()

        let recorder = FeedbackDuckVoiceRecorder(
            sessionController: session,
            engineFactory: { _ in engine },
            writerFactory: { writer },
            transcriber: AudioOnlyTranscriber(),
            haptics: FakeHapticPlayer(),
            timer: FakeRecorderTimer(),
            now: { clock.now }
        )

        let started = recorder.start(
            useTranscriber: false,
            onElapsedSeconds: { _ in },
            onAssetState: { _ in },
            onTranscript: { _ in },
            onAutoStop: { _ in }
        )
        #expect(started)

        clock.advance(by: 0.85)
        let result = await recorder.stop()

        #expect(result == .droppedTooShort)
        #expect(writer.cancelCount == 1)
        #expect(writer.finishCount == 0)
        #expect(session.restoreCalls.count == 1)
        #expect(session.activeSnapshot.category == .ambient)
    }

    @Test("Recorder stops cleanly on interruption or route change and restores session")
    func recorderStopsOnInterruptionAndRouteChange() async {
        for event in [AudioSessionInterruptionEvent.interruptionBegan, .routeUnavailable] {
            let session = FakeAudioSessionController()
            let engine = FakeRecordingEngine()
            let writer = FakeAudioWriter()
            let clock = FakeClock()

            let recorder = FeedbackDuckVoiceRecorder(
                sessionController: session,
                engineFactory: { _ in engine },
                writerFactory: { writer },
                transcriber: AudioOnlyTranscriber(),
                haptics: FakeHapticPlayer(),
                timer: FakeRecorderTimer(),
                now: { clock.now }
            )

            var autoStopResult: VoiceRecordingStopResult?
            let started = recorder.start(
                useTranscriber: false,
                onElapsedSeconds: { _ in },
                onAssetState: { _ in },
                onTranscript: { _ in },
                onAutoStop: { autoStopResult = $0 }
            )
            #expect(started)

            clock.advance(by: 2.3)
            session.emit(event)
            let stopped = await waitUntil { recorder.state == .idle && autoStopResult != nil }
            #expect(stopped)

            #expect(recorder.state == .idle)
            #expect(session.restoreCalls.count == 1)
            #expect(autoStopResult == .finished(m4aData: writer.outputData, durationMs: 2300))
        }
    }

    @Test("AVAssetWriterAACWriter encodes mono 24 kbps AAC-LC .m4a playable by AVAudioPlayer")
    func aacWriterProducesValidM4A() async throws {
        let writer = AVAssetWriterAACWriter()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-voice-\(UUID().uuidString).m4a")
        try writer.open(url: tempURL, inputFormat: format)

        let framesPerChunk: AVAudioFrameCount = 4800
        for _ in 0 ..< 15 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: framesPerChunk))
            buffer.frameLength = framesPerChunk
            if let channels = buffer.floatChannelData {
                for frame in 0 ..< Int(framesPerChunk) {
                    let sample = sin(Float(frame) * 0.05) * 0.2
                    channels[0][frame] = sample
                    channels[1][frame] = sample
                }
            }
            writer.write(buffer)
        }

        let result = try await writer.finish()
        let m4aData = result.data
        #expect(!m4aData.isEmpty)
        #expect(m4aData.count < 12000)
        #expect(m4aData.count <= FeedbackDuckContract.maximumAudioBytes)
        #expect(m4aData.dropFirst(4).prefix(4) == Data("ftyp".utf8))
        let majorBrand = String(bytes: m4aData.dropFirst(8).prefix(4), encoding: .utf8)
        #expect(majorBrand.map { ["M4A ", "isom", "mp42"].contains($0) } == true)
        #expect(hasMP4Box("moov", in: m4aData))
        let durationMs = try #require(result.durationMs)
        #expect((1450 ... 1550).contains(durationMs))
        #expect(!FileManager.default.fileExists(atPath: tempURL.path))

        let player = try AVAudioPlayer(data: m4aData)
        #expect(player.duration > 1.0)
        #expect(abs(durationMs - Int((player.duration * 1000).rounded())) <= 50)
    }

    private func hasMP4Box(_ fourCC: String, in data: Data) -> Bool {
        var offset = 0
        while offset + 8 <= data.count {
            let size = data.subdata(in: offset ..< offset + 4).withUnsafeBytes {
                UInt32(bigEndian: $0.load(as: UInt32.self))
            }
            let type = String(bytes: data.subdata(in: offset + 4 ..< offset + 8), encoding: .utf8)
            if type == fourCC {
                return true
            }
            if size == 1 {
                guard offset + 16 <= data.count else { break }
                let extendedSize = data.subdata(in: offset + 8 ..< offset + 16).withUnsafeBytes {
                    UInt64(bigEndian: $0.load(as: UInt64.self))
                }
                guard extendedSize >= 16, extendedSize <= UInt64(data.count - offset) else { break }
                offset += Int(extendedSize)
            } else if size == 0 {
                break
            } else {
                guard size >= 8 else { break }
                offset += Int(size)
            }
        }
        return false
    }

    @Test("Audio player configures playback session and restores previous host session afterwards")
    func audioPlayerRestoresSession() {
        let session = FakeAudioSessionController(
            initialCategory: .ambient,
            initialMode: .default,
            initialOptions: [.mixWithOthers]
        )
        let playbackEngine = FakePlaybackEngine()
        let player = FeedbackDuckAudioPlayer(sessionController: session, engine: playbackEngine)
        let sampleData = Data([0x00, 0x01, 0x02])

        player.togglePlayPause(data: sampleData)
        #expect(player.isPlaying)
        #expect(session.beginPlaybackCalls == 1)
        #expect(session.activeSnapshot.category == .playback)

        player.togglePlayPause(data: sampleData)
        #expect(!player.isPlaying)
        #expect(session.restoreCalls.count == 1)
        #expect(session.activeSnapshot.category == .ambient)
        #expect(session.activeSnapshot.options == [.mixWithOthers])

        player.togglePlayPause(data: sampleData)
        #expect(player.isPlaying)
        playbackEngine.simulateCompletion()
        #expect(!player.isPlaying)
        #expect(session.restoreCalls.count == 2)
        #expect(session.activeSnapshot.category == .ambient)
    }
}
