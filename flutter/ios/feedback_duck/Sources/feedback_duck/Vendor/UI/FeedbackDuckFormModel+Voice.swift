import Foundation

extension FeedbackDuckFormModel {
    var canShowMicButton: Bool {
        fields.voice == .optional && !isPublicRepo
    }

    var hasVoiceNoteRow: Bool {
        !isPublicRepo && recordedVoiceNote != nil
    }

    var isDownloadingSpeechModel: Bool {
        if case .downloading = speechAssetState {
            return true
        }
        return false
    }

    var speechDownloadProgress: Double? {
        if case let .downloading(progress) = speechAssetState {
            return progress
        }
        return nil
    }

    func toggleVoiceRecording() async {
        if isRecordingVoice {
            await stopVoiceRecording()
        } else {
            await startVoiceRecording()
        }
    }

    func startVoiceRecording() async {
        guard canShowMicButton, !isRecordingVoice else { return }
        voicePlayer.stop()
        voiceError = nil
        voicePermissionDenied = false
        speechAssetState = .idle

        let permissions = await voiceRecorder.requestPermissions()
        guard permissions.micGranted else {
            voicePermissionDenied = true
            return
        }

        voicePrefixBeforeRecording = message
        voiceLastMergedMessage = nil
        voiceAnchoredTranscript = ""
        voiceLastAppliedTranscript = ""
        voiceHadTranscriptInSession = false
        recordingElapsedSeconds = 0

        let started = voiceRecorder.start(
            useTranscriber: permissions.speechGranted,
            onElapsedSeconds: { [weak self] seconds in
                self?.recordingElapsedSeconds = seconds
            },
            onAssetState: { [weak self] assetState in
                self?.speechAssetState = assetState
            },
            onTranscript: { [weak self] segment in
                self?.applyLiveTranscript(segment)
            },
            onAutoStop: { [weak self] result in
                self?.applyStoppedRecording(result)
            }
        )
        if started {
            isRecordingVoice = true
        } else {
            voiceError = strings.string(for: "feedback.form.error.audio_invalid")
        }
    }

    func stopVoiceRecording() async {
        guard isRecordingVoice else { return }
        let result = await voiceRecorder.stop()
        applyStoppedRecording(result)
    }

    func cancelVoiceRecording() {
        guard isRecordingVoice else { return }
        isRecordingVoice = false
        speechAssetState = .idle
        voiceLastMergedMessage = nil
        voiceAnchoredTranscript = ""
        voiceLastAppliedTranscript = ""
        Task { @MainActor [voiceRecorder] in
            await voiceRecorder.cancel()
        }
    }

    func applyLiveTranscript(_ segment: TranscriptSegment) {
        let trimmedTranscript = segment.combinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return }

        if voiceLastMergedMessage == nil {
            voicePrefixBeforeRecording = message
            voiceAnchoredTranscript = ""
        } else if message != voiceLastMergedMessage {
            voicePrefixBeforeRecording = message
            voiceAnchoredTranscript = voiceLastAppliedTranscript
        }

        let delta = FeedbackDuckTranscriptMerger.suffix(
            of: trimmedTranscript,
            beyond: voiceAnchoredTranscript
        )
        voiceLastAppliedTranscript = trimmedTranscript
        guard !delta.isEmpty else {
            if message != voiceLastMergedMessage {
                voiceLastMergedMessage = message
            }
            return
        }

        let merged = FeedbackDuckTranscriptMerger.merge(
            transcript: delta,
            into: voicePrefixBeforeRecording
        )
        voiceLastMergedMessage = merged
        message = merged
        voiceHadTranscriptInSession = true
        dictated = true
    }

    func applyStoppedRecording(_ result: VoiceRecordingStopResult) {
        isRecordingVoice = false
        speechAssetState = .idle
        voiceLastMergedMessage = nil
        voiceAnchoredTranscript = ""
        voiceLastAppliedTranscript = ""

        switch result {
        case let .finished(m4aData, durationMs):
            recordedVoiceNote = VoiceNote(
                m4aData: m4aData,
                durationMs: durationMs,
                dictated: voiceHadTranscriptInSession
            )
            isVoiceNoteAttached = false
            voiceError = nil

        case .droppedTooShort:
            break

        case .failed:
            voiceError = strings.string(for: "feedback.form.error.audio_invalid")
        }
    }

    func toggleVoicePlayback() {
        guard let data = recordedVoiceNote?.m4aData ?? preparedReport?.voiceNote?.m4aData else { return }
        voicePlayer.togglePlayPause(data: data)
    }

    func stopVoicePlayback() {
        voicePlayer.stop()
    }

    func deleteVoiceNote() {
        voicePlayer.stop()
        recordedVoiceNote = nil
        isVoiceNoteAttached = false
        voiceError = nil
        if preparedReport != nil {
            preparedReport?.voiceNote = nil
            if FeedbackDuckText.trim(preparedReport?.message ?? "").isEmpty {
                preparedReport = nil
                path.removeAll { $0 == .preview }
            }
        }
    }

    func resetVoiceState() {
        cancelVoiceRecording()
        voicePlayer.stop()
        recordedVoiceNote = nil
        isVoiceNoteAttached = false
        dictated = false
        voiceError = nil
        voicePermissionDenied = false
        speechAssetState = .idle
        recordingElapsedSeconds = 0
        voicePrefixBeforeRecording = ""
        voiceLastMergedMessage = nil
        voiceAnchoredTranscript = ""
        voiceLastAppliedTranscript = ""
        voiceHadTranscriptInSession = false
    }
}
