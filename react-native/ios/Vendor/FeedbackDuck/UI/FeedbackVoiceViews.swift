import SwiftUI

struct FeedbackVoiceAccessoryBar: View {
    @Bindable var model: FeedbackDuckFormModel
    let palette: FeedbackDuckPalette

    var body: some View {
        HStack(spacing: 8) {
            if model.isRecordingVoice {
                recordingStatus
                Spacer(minLength: 8)
                stopButton
            } else {
                Spacer(minLength: 8)
                micButton
            }
        }
        .padding(.top, 2)
    }

    private var recordingStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(palette.danger)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(FeedbackDuckTranscriptMerger.formatDuration(seconds: model.recordingElapsedSeconds))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(palette.ink)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(
                    FeedbackDuckTranscriptMerger.voiceOverDuration(seconds: model.recordingElapsedSeconds)
                )
                .accessibilityIdentifier("feedback.form.voice.timer")

            if model.isDownloadingSpeechModel {
                Group {
                    if let progress = model.speechDownloadProgress {
                        ProgressView(value: progress)
                            .frame(width: 36)
                    } else {
                        ProgressView()
                    }
                }
                .controlSize(.small)
                .tint(palette.accent)
                .accessibilityIdentifier("feedback.form.voice.downloadProgress")
            }
        }
    }

    private var micButton: some View {
        let label = model.strings.string(for: "feedback.form.voice.mic")
        return Button {
            Task { await model.toggleVoiceRecording() }
        } label: {
            Image(systemName: "mic.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("feedback.form.voice.mic")
    }

    private var stopButton: some View {
        let label = model.strings.string(for: "feedback.form.voice.stop")
        return Button {
            Task { await model.toggleVoiceRecording() }
        } label: {
            Image(systemName: "stop.circle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.danger)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("feedback.form.voice.stop")
    }
}

struct FeedbackFormVoiceSectionView: View {
    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let note = model.recordedVoiceNote {
                voiceCard(note: note)
            }
            if let error = model.voiceError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feedback.form.voice.error")
            }
        }
    }

    private func voiceCard(note: VoiceNote) -> some View {
        let attachTitle = model.strings.string(for: "feedback.form.voice.attach")
        return VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $model.isVoiceNoteAttached) {
                Text(attachTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(palette.accent)
            .accessibilityIdentifier("feedback.form.voice.attach")

            Rectangle()
                .fill(palette.line)
                .frame(height: 1)

            voiceCardControls(note: note)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
    }

    private func voiceCardControls(note: VoiceNote) -> some View {
        let rowTitle = model.strings.string(for: "feedback.form.voice.title")
        let deleteTitle = model.strings.string(for: "feedback.form.voice.delete")
        return HStack(spacing: 10) {
            Button {
                model.toggleVoicePlayback()
            } label: {
                Image(systemName: model.voicePlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                    .overlay(
                        RoundedRectangle(cornerRadius: theme.controlRadius)
                            .strokeBorder(palette.line, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rowTitle)
            .accessibilityValue(FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: note.durationMs))
            .accessibilityIdentifier("feedback.form.voice.play")

            VStack(alignment: .leading, spacing: 2) {
                Text(rowTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(FeedbackDuckTranscriptMerger.formatDuration(durationMs: note.durationMs))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(palette.muted)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(
                        FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: note.durationMs)
                    )
            }

            Spacer(minLength: 8)

            Button {
                model.deleteVoiceNote()
            } label: {
                Text(deleteTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.danger)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(deleteTitle)
            .accessibilityIdentifier("feedback.form.voice.delete")
        }
    }
}

struct FeedbackPreviewVoicePanelView: View {
    @Bindable var model: FeedbackDuckFormModel
    let voiceNote: VoiceNote
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        let title = model.strings.string(for: "feedback.form.voice.title")
        let deleteTitle = model.strings.string(for: "feedback.form.voice.delete")
        let retentionNote = model.strings.string(for: "feedback.preview.voice_note")

        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)

            HStack(spacing: 12) {
                Button {
                    model.toggleVoicePlayback()
                } label: {
                    Image(systemName: model.voicePlayer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.controlRadius)
                                .strokeBorder(palette.line, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: voiceNote.durationMs))
                .accessibilityIdentifier("feedback.preview.voice.play")

                Text(FeedbackDuckTranscriptMerger.formatDuration(durationMs: voiceNote.durationMs))
                    .font(theme.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(palette.ink)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityLabel(
                        FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: voiceNote.durationMs)
                    )
                    .accessibilityIdentifier("feedback.preview.voice.duration")

                Spacer(minLength: 8)

                Button {
                    model.deleteVoiceNote()
                } label: {
                    Text(deleteTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.danger)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSendingPrepared)
                .accessibilityLabel(deleteTitle)
                .accessibilityIdentifier("feedback.preview.voice.delete")
            }

            Text(retentionNote)
                .font(.footnote)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("feedback.preview.voice_note")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.preview.voice")
    }
}
