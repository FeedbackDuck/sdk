import AVKit
import SwiftUI

/// Floating stop pill with the running `m:ss` timer. It lives in its own window.
struct FeedbackStopPillView: View {
    @Environment(\.colorScheme) private var colorScheme

    let session: FeedbackDuckVideoSession
    let strings: FeedbackDuckStrings
    let theme: FeedbackDuckTheme
    let a11yID: String
    let onPillFrameChange: (CGRect) -> Void

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        VStack {
            pill(palette: palette)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { onPillFrameChange(proxy.frame(in: .global)) }
                            .onChange(of: proxy.frame(in: .global)) { _, frame in
                                onPillFrameChange(frame)
                            }
                    }
                )
                .padding(.top, 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pill(palette: FeedbackDuckPalette) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(palette.danger)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)

            Text(FeedbackDuckVideoRules.clock(durationMs: session.elapsedSeconds * 1000))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.ink)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(strings.string(for: "feedback.video.recording"))
                .accessibilityValue(FeedbackDuckVideoRules.clock(durationMs: session.elapsedSeconds * 1000))
                .accessibilityIdentifier("feedback.video.timer")

            if session.isRecordingAudio {
                Image(systemName: "mic.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.danger)
                    .accessibilityLabel(strings.string(for: "feedback.video.mic_active"))
                    .accessibilityIdentifier("feedback.video.mic_active")
            }

            Spacer(minLength: 8)

            Button {
                Task { await session.stop() }
            } label: {
                Label(strings.string(for: "feedback.video.stop"), systemImage: "stop.fill")
                    .labelStyle(.iconOnly)
                    .font(.body.weight(.bold))
                    .foregroundStyle(palette.onAccent)
                    .frame(width: 40, height: 40)
                    .background(palette.danger, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strings.string(for: "feedback.video.stop"))
            .accessibilityIdentifier(a11yID)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(palette.line, lineWidth: 1))
        .frame(maxWidth: 260)
        .accessibilityElement(children: .contain)
    }
}

/// Form row for one recorded clip: thumbnail, duration, play, delete.
struct FeedbackFormVideoSectionView: View {
    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette
    @State private var playerURL: IdentifiableURL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let clip = model.recordedVideoClip {
                videoCard(clip: clip)
            }
            if model.videoNeedsTrim {
                trimOffer
            }
            if let error = model.videoError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feedback.video.error")
            }
        }
        .sheet(item: $playerURL) { item in
            FeedbackVideoPlayerSheet(url: item.url)
        }
    }

    private func videoCard(clip: VideoClip) -> some View {
        let title = model.strings.string(for: "feedback.video.title")
        let deleteTitle = model.strings.string(for: "feedback.video.delete")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                thumbnail
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(palette.ink)
                    Text(FeedbackDuckVideoRules.clock(durationMs: clip.durationMs))
                        .font(.footnote).monospacedDigit().foregroundStyle(palette.muted)
                        .environment(\.layoutDirection, .leftToRight)
                        .accessibilityLabel(
                            FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: clip.durationMs)
                        )
                        .accessibilityIdentifier("feedback.video.duration")
                }
                Spacer(minLength: 8)
                playButton(clip: clip)
                deleteButton(title: deleteTitle)
            }
            Text(model.strings.string(for: clip.hasAudio ? "feedback.video.note_audio" : "feedback.video.note"))
                .font(.footnote)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("feedback.video.note")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.video.row")
        .task(id: clip.fileURL) {
            await model.loadVideoThumbnail(for: clip)
        }
    }

    private var thumbnail: some View {
        Group {
            if let image = model.videoThumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "video")
                    .font(.title3)
                    .foregroundStyle(palette.muted)
            }
        }
        .frame(width: 72, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityHidden(true)
        .accessibilityIdentifier("feedback.video.thumbnail")
    }

    private func playButton(clip: VideoClip) -> some View {
        let title = model.strings.string(for: "feedback.video.play")
        return Button {
            playerURL = IdentifiableURL(url: clip.fileURL)
        } label: {
            Image(systemName: "play.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.ink)
                .frame(width: 44, height: 44)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.controlRadius)
                        .strokeBorder(palette.line, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: clip.durationMs))
        .accessibilityIdentifier("feedback.video.play")
    }

    private func deleteButton(title: String) -> some View {
        Button {
            model.deleteVideoClip()
        } label: {
            Image(systemName: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.danger)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("feedback.video.delete")
    }

    private var trimOffer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.strings.string(for: "feedback.video.trim_needed"))
                .font(.footnote)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await model.trimVideoClip() }
            } label: {
                Text(model.strings.string(for: "feedback.video.trim"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            }
            .buttonStyle(.plain)
            .disabled(model.isTrimmingVideo)
            .accessibilityIdentifier("feedback.video.trim")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.video.trim_offer")
    }
}

/// Preview page panel for one attached clip.
struct FeedbackPreviewVideoPanelView: View {
    @Bindable var model: FeedbackDuckFormModel
    let clip: VideoClip
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette
    @State private var playerURL: IdentifiableURL?

    var body: some View {
        let title = model.strings.string(for: "feedback.video.title")
        let deleteTitle = model.strings.string(for: "feedback.video.delete")
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)

            HStack(spacing: 12) {
                Button {
                    playerURL = IdentifiableURL(url: clip.fileURL)
                } label: {
                    Group {
                        if let image = model.videoThumbnail {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "play.fill")
                                .font(.title3)
                                .foregroundStyle(palette.ink)
                        }
                    }
                    .frame(width: 96, height: 64)
                    .background(palette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(palette.line, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.strings.string(for: "feedback.video.play"))
                .accessibilityValue(FeedbackDuckTranscriptMerger.voiceOverDuration(durationMs: clip.durationMs))
                .accessibilityIdentifier("feedback.video.play")

                Text(FeedbackDuckVideoRules.clock(durationMs: clip.durationMs))
                    .font(theme.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(palette.ink)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("feedback.video.duration")

                Spacer(minLength: 8)

                Button {
                    model.deleteVideoClip()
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
                .accessibilityIdentifier("feedback.video.delete")
            }

            Text(model.strings.string(for: clip.hasAudio ? "feedback.video.note_audio" : "feedback.video.note"))
                .font(.footnote)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("feedback.video.note")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.video.preview")
        .task(id: clip.fileURL) {
            await model.loadVideoThumbnail(for: clip)
        }
        .sheet(item: $playerURL) { item in
            FeedbackVideoPlayerSheet(url: item.url)
        }
    }
}

/// A URL wrapper for `.sheet(item:)`.
struct IdentifiableURL: Identifiable {
    let url: URL
    var id: String {
        url.absoluteString
    }
}

/// In-SDK playback. No new dependency.
struct FeedbackVideoPlayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) {
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        NavigationStack {
            VideoPlayer(player: player)
                .ignoresSafeArea()
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.body.weight(.semibold))
                        }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("feedback.video.player.close")
                    }
                }
        }
        .onDisappear { player.pause() }
        .accessibilityIdentifier("feedback.video.player")
    }
}

/// Form entry point for a screen recording. Shown only when video is opted in,
/// the repo is private, and ReplayKit is available.
struct FeedbackRecordScreenButton: View {
    let model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        let title = model.strings.string(for: "feedback.video.record")
        Button {
            model.startVideoRecording()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "video.badge.plus")
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(theme.bodyFont.weight(.semibold))
            }
            .foregroundStyle(palette.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .overlay(
                RoundedRectangle(cornerRadius: theme.controlRadius)
                    .strokeBorder(palette.line, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("feedback.video.record")
    }
}
