import AVFAudio
import Foundation

/// Pure sound gates. The session category `.ambient` also mutes the sound on the silent switch.
enum FeedbackDuckSoundGate {
    static func shouldPlay(
        enabled: Bool,
        source: FeedbackDuckSoundSource?,
        isSilentMode: Bool
    ) -> Bool {
        enabled && source != nil && !isSilentMode
    }
}

/// Plays one short quack. It never throws into the host app.
@MainActor
final class FeedbackDuckSoundPlayer {
    private var player: AVAudioPlayer?

    func playOpen(_ sounds: FeedbackDuckSounds) {
        play(sounds.open, bundledName: "quack-open", enabled: sounds.enabled)
    }

    func playSent(_ sounds: FeedbackDuckSounds) {
        play(sounds.sent, bundledName: "quack-sent", enabled: sounds.enabled)
    }

    func play(_ source: FeedbackDuckSoundSource?, bundledName: String, enabled: Bool) {
        let session = AVAudioSession.sharedInstance()
        guard FeedbackDuckSoundGate.shouldPlay(
            enabled: enabled,
            source: source,
            isSilentMode: session.secondaryAudioShouldBeSilencedHint
        ), let source, let url = resolve(source, bundledName: bundledName) else { return }
        do {
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            player.play()
            self.player = player
        } catch {
            // A missing or broken sound never crashes the host app.
            player = nil
        }
    }
}

private extension FeedbackDuckSoundPlayer {
    func resolve(_ source: FeedbackDuckSoundSource, bundledName: String) -> URL? {
        switch source {
        case .bundled:
            Bundle.module.url(forResource: bundledName, withExtension: "caf")
        case let .file(url):
            FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }
}
