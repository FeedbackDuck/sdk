import AVFoundation
import Foundation
import Observation

@MainActor
protocol FeedbackDuckAudioPlaybackEngine: AnyObject {
    func play(data: Data, onFinish: @escaping @MainActor () -> Void) throws
    func stop()
}

@MainActor
final class AVAudioPlayerPlaybackEngine: NSObject, FeedbackDuckAudioPlaybackEngine, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var onFinish: (@MainActor () -> Void)?

    func play(data: Data, onFinish: @escaping @MainActor () -> Void) throws {
        stop()
        let audioPlayer = try AVAudioPlayer(data: data)
        audioPlayer.delegate = self
        guard audioPlayer.prepareToPlay(), audioPlayer.play() else {
            throw VoiceRecorderEngineError.invalidInputFormat
        }
        player = audioPlayer
        self.onFinish = onFinish
    }

    func stop() {
        player?.stop()
        player = nil
        onFinish = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in
            self?.finishPlayback()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_: AVAudioPlayer, error _: (any Error)?) {
        Task { @MainActor [weak self] in
            self?.finishPlayback()
        }
    }

    private func finishPlayback() {
        let callback = onFinish
        player = nil
        onFinish = nil
        callback?()
    }
}

/// Plays recorded `.m4a` audio with `AVAudioPlayer` and always restores the host audio session afterwards.
@MainActor
@Observable
final class FeedbackDuckAudioPlayer {
    private(set) var isPlaying = false

    private let sessionController: any FeedbackDuckAudioSessionControlling
    private let engine: any FeedbackDuckAudioPlaybackEngine
    private var savedSession: AudioSessionSnapshot?
    private var observerToken: AnyObject?

    init(
        sessionController: any FeedbackDuckAudioSessionControlling = AVAudioSessionController(),
        engine: any FeedbackDuckAudioPlaybackEngine = AVAudioPlayerPlaybackEngine()
    ) {
        self.sessionController = sessionController
        self.engine = engine
    }

    func togglePlayPause(data: Data) {
        if isPlaying {
            stop()
            return
        }
        startPlayback(data: data)
    }

    func stop() {
        guard isPlaying || savedSession != nil else { return }
        engine.stop()
        sessionController.stopObservingEvents(observerToken)
        observerToken = nil
        isPlaying = false
        if let savedSession {
            self.savedSession = nil
            sessionController.restoreSession(savedSession)
        }
    }

    private func startPlayback(data: Data) {
        stop()
        guard let snapshot = try? sessionController.beginPlaybackSession() else {
            return
        }
        savedSession = snapshot
        observerToken = sessionController.startObservingEvents { [weak self] _ in
            self?.stop()
        }
        do {
            try engine.play(data: data) { [weak self] in
                self?.stop()
            }
            isPlaying = true
        } catch {
            stop()
        }
    }
}
