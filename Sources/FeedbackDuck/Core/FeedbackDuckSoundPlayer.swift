import AudioToolbox
import AVFAudio
import Foundation

/// How the form was asked to open. Only a user action (bubble tap or shake) plays the open quack.
enum FeedbackDuckOpenTrigger: Sendable {
    case bubble
    case shake
    case programmatic
    case video

    var playsOpenSound: Bool {
        switch self {
        case .bubble, .shake: true
        case .programmatic, .video: false
        }
    }
}

/// The seam for the two quacks. A test can count the calls without real audio.
@MainActor
protocol FeedbackDuckSoundPlaying: AnyObject {
    func playOpen(_ sounds: FeedbackDuckSounds)
    func playSent(_ sounds: FeedbackDuckSounds)
}

/// Pure sound gates. System Sound Services obeys the silent switch, so no session check is needed.
enum FeedbackDuckSoundGate {
    static func shouldPlay(enabled: Bool, source: FeedbackDuckSoundSource?) -> Bool {
        enabled && source != nil
    }
}

/// Plays one short quack with System Sound Services. It never throws into the host app.
///
/// System Sound Services changes no audio session. It respects the silent switch and mixes with
/// other audio, so the host app keeps its own category and activation state.
@MainActor
final class FeedbackDuckSoundPlayer: FeedbackDuckSoundPlaying {
    /// System Sound Services accepts short CAF, AIF, and WAV files. Longer files use other APIs.
    private static let supportedExtensions: Set<String> = ["caf", "aif", "aiff", "wav"]
    private static let maxDuration: TimeInterval = 30
    private nonisolated(unsafe) static let failureLock = NSLock()
    private nonisolated(unsafe) static var didLogFailure = false

    private var soundIDs: [String: SystemSoundID] = [:]

    deinit {
        for soundID in soundIDs.values {
            AudioServicesDisposeSystemSoundID(soundID)
        }
    }

    func playOpen(_ sounds: FeedbackDuckSounds) {
        play(sounds.open, bundledName: "quack-open", enabled: sounds.enabled)
    }

    func playSent(_ sounds: FeedbackDuckSounds) {
        play(sounds.sent, bundledName: "quack-sent", enabled: sounds.enabled)
    }

    func play(_ source: FeedbackDuckSoundSource?, bundledName: String, enabled: Bool) {
        guard FeedbackDuckSoundGate.shouldPlay(enabled: enabled, source: source),
              let source,
              let url = resolve(source, bundledName: bundledName),
              let soundID = soundID(for: url) else { return }
        AudioServicesPlaySystemSound(soundID)
    }
}

private extension FeedbackDuckSoundPlayer {
    func soundID(for url: URL) -> SystemSoundID? {
        let key = url.absoluteString
        if let cached = soundIDs[key] {
            return cached
        }
        guard Self.isSupported(url) else {
            Self.logFailureOnce()
            return nil
        }
        var soundID: SystemSoundID = 0
        let status = AudioServicesCreateSystemSoundID(url as CFURL, &soundID)
        guard status == kAudioServicesNoError else {
            Self.logFailureOnce()
            AudioServicesDisposeSystemSoundID(soundID)
            return nil
        }
        soundIDs[key] = soundID
        return soundID
    }

    func resolve(_ source: FeedbackDuckSoundSource, bundledName: String) -> URL? {
        switch source {
        case .bundled:
            FeedbackDuckBundle.resources.url(forResource: bundledName, withExtension: "caf")
        case let .file(url):
            FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// True for a short file in a format that System Sound Services can load.
    static func isSupported(_ url: URL) -> Bool {
        guard supportedExtensions.contains(url.pathExtension.lowercased()),
              let file = try? AVAudioFile(forReading: url) else { return false }
        let sampleRate = file.processingFormat.sampleRate
        guard sampleRate > 0 else { return false }
        let duration = Double(file.length) / sampleRate
        return duration > 0 && duration <= maxDuration
    }

    /// One log line per process. A broken sound must never reach the host app.
    nonisolated static func logFailureOnce() {
        failureLock.lock()
        defer { failureLock.unlock() }
        guard !didLogFailure else { return }
        didLogFailure = true
        NSLog("FeedbackDuck: a quack sound is missing, too long, or unsupported. The sound is skipped.")
    }
}
