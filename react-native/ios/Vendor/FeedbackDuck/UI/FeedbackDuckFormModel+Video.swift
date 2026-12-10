import Foundation
import UIKit

extension FeedbackDuckFormModel {
    /// The form shows "Record screen" only for a private repo, with video opted in, and
    /// while ReplayKit is available (not the simulator, AirPlay, or another recorder).
    var canShowRecordButton: Bool {
        guard !isPublicRepo, fields.video == .optional, !isRecordingVoice else { return false }
        return videoSession.isAvailable && !videoSession.isRecording
    }

    var hasVideoRow: Bool {
        guard fields.video != .off, !isPublicRepo else { return false }
        return recordedVideoClip != nil
    }

    var hasVideoNotice: Bool {
        videoError != nil
    }

    /// Hides the form, then starts capture. The runtime presents a new form with the clip.
    func startVideoRecording() {
        guard canShowRecordButton else { return }
        let session = videoSession
        onHideForRecording()
        Task { await session.start(source: .form) }
    }

    /// Applies the outcome the coordinator produced after Stop or an interruption.
    func applyVideoOutcome(_ outcome: FeedbackDuckVideoOutcome?) {
        guard let outcome else { return }
        switch outcome {
        case let .ready(clip):
            setVideoClip(clip, needsTrim: false)
        case let .needsTrim(clip):
            setVideoClip(clip, needsTrim: true)
        case .droppedTooShort:
            videoError = strings.string(for: "feedback.video.error.too_short")
        case .tooLarge:
            videoError = strings.string(for: "feedback.video.error.too_large")
        case .declined:
            videoError = strings.string(for: "feedback.video.error.declined")
        case .unavailable:
            videoError = strings.string(for: "feedback.video.error.unavailable")
        case .failed:
            videoError = strings.string(for: "feedback.video.error.failed")
        }
    }

    /// Re-encodes the last 20 s after the user accepts the size-guard offer.
    func trimVideoClip() async {
        guard let clip = recordedVideoClip, !isTrimmingVideo else { return }
        isTrimmingVideo = true
        let outcome = await videoSession.trim(clip)
        isTrimmingVideo = false
        switch outcome {
        case let .ready(trimmed):
            FeedbackDuckVideoFiles.removeIfTemporary(clip.fileURL)
            setVideoClip(trimmed, needsTrim: false)
        case .tooLarge:
            videoError = strings.string(for: "feedback.video.error.too_large")
        case .failed:
            videoError = strings.string(for: "feedback.video.error.failed")
        case .declined, .unavailable, .droppedTooShort, .needsTrim:
            break
        }
    }

    /// Deletes the clip, its thumbnail, its temp file, and any draft sidecar.
    func deleteVideoClip() {
        let url = recordedVideoClip?.fileURL
        resetVideoState(discardTemporaryFile: true)
        if let url {
            FeedbackDuckVideoFiles.removeIfTemporary(url)
        }
        // The in-memory waiting draft must not hold a URL whose sidecar is gone.
        waitingDraft?.videoClip = nil
        lastSentReport?.videoClip = nil
        Task { [store] in
            try? await store.removeDraftVideoClip()
        }
        guard preparedReport != nil else { return }
        preparedReport?.videoClip = nil
        let hasMessage = !FeedbackDuckText.trim(preparedReport?.message ?? "").isEmpty
        if !hasMessage, preparedReport?.voiceNote == nil {
            preparedReport = nil
            path.removeAll { $0 == .preview }
        }
    }

    /// Clearing the clip never touches the draft sidecar unless `discardTemporaryFile` is set.
    func resetVideoState(discardTemporaryFile: Bool) {
        if discardTemporaryFile, let url = recordedVideoClip?.fileURL {
            FeedbackDuckVideoFiles.removeIfTemporary(url)
        }
        recordedVideoClip = nil
        videoThumbnail = nil
        videoNeedsTrim = false
        isTrimmingVideo = false
        videoError = nil
    }

    /// Loads the first frame once per clip.
    func loadVideoThumbnail(for clip: VideoClip) async {
        guard videoThumbnail == nil, recordedVideoClip?.fileURL == clip.fileURL else { return }
        let image = await FeedbackDuckVideoThumbnail.image(for: clip.fileURL)
        guard recordedVideoClip?.fileURL == clip.fileURL else { return }
        videoThumbnail = image
    }

    private func setVideoClip(_ clip: VideoClip, needsTrim: Bool) {
        recordedVideoClip = clip
        videoNeedsTrim = needsTrim
        videoThumbnail = nil
        videoError = videoSession.didFallbackToMutedAudio
            ? strings.string(for: "feedback.video.mic_muted_notice")
            : nil
    }
}
