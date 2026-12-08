import SwiftUI

struct FeedbackPreviewView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBlock
                    if let report = model.preparedReport {
                        reportPanel(report)
                        diagnosticsPanel
                        if let voiceNote = report.voiceNote, !model.isPublicRepo {
                            FeedbackPreviewVoicePanelView(
                                model: model,
                                voiceNote: voiceNote,
                                theme: theme,
                                palette: palette
                            )
                        }
                        if let clip = report.videoClip, !model.isPublicRepo {
                            FeedbackPreviewVideoPanelView(
                                model: model,
                                clip: clip,
                                theme: theme,
                                palette: palette
                            )
                        }
                        if let screenshotImage = Self.screenshotImage(from: report) {
                            screenshotPanel(screenshotImage)
                        }
                        privacyNote(hasScreenshot: report.screenshotData != nil, hasVideo: report.videoClip != nil)
                        if let issueURL = model.prefilledIssueURL {
                            githubLink(issueURL)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            footerBar
        }
        .background(palette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .onAppear {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .onDisappear {
            model.stopVoicePlayback()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.headline)
                    .foregroundStyle(palette.ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isSendingPrepared)
            .accessibilityLabel(model.strings.string(for: "feedback.common.back"))
            Spacer()
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 8)
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.strings.string(for: "feedback.preview.title"))
                .font(theme.titleFont)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("feedback.preview.text")
            Text(model.strings.string(for: "feedback.preview.lead"))
                .font(theme.bodyFont)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func reportPanel(_ report: FeedbackReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.typeLabel(for: report.type).uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)

            if let title = report.title {
                Text(title)
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !report.message.isEmpty {
                Text(report.message)
                    .font(theme.bodyFont)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let email = report.email, !model.isPublicRepo {
                Text(email)
                    .font(.subheadline)
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
    }

    private var diagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.strings.string(for: "feedback.preview.also_sent").uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                diagnosticRow(
                    label: model.strings.string(for: "feedback.preview.os"),
                    value: model.displayOSValue()
                )
                diagnosticRow(
                    label: model.strings.string(for: "feedback.preview.app_version"),
                    value: model.displayAppVersionValue()
                )
                diagnosticRow(
                    label: model.strings.string(for: "feedback.preview.language"),
                    value: model.diagnostics.locale
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
    }

    private func diagnosticRow(label: String, value: String) -> some View {
        GridRow {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(palette.muted)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func screenshotPanel(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.strings.string(for: "feedback.preview.screenshot").uppercased())
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(palette.muted)

            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: theme.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: theme.cardRadius)
                        .strokeBorder(palette.line, lineWidth: 1)
                )
                .accessibilityIdentifier("feedback.preview.screenshot")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
    }

    private func githubLink(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Link(destination: url) {
                HStack(spacing: 6) {
                    Text(model.strings.string(for: "feedback.preview.github_link"))
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("feedback.preview.github")
            Text(model.strings.string(for: "feedback.preview.github_note"))
                .font(.footnote)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func privacyNote(hasScreenshot: Bool, hasVideo: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: model.isPublicRepo ? "globe" : "lock")
                .font(.callout.weight(.medium))
                .foregroundStyle(palette.muted)
                .padding(.top, 2)
            Group {
                if model.isPublicRepo {
                    Text(model.strings.string(for: "feedback.preview.public"))
                        .accessibilityIdentifier("feedback.preview.public")
                } else if hasScreenshot {
                    Text(model.strings.string(for: "feedback.preview.private_screenshot"))
                } else if hasVideo {
                    Text(model.strings.string(for: "feedback.preview.private_video"))
                        .accessibilityIdentifier("feedback.preview.private_video")
                } else {
                    Text(model.strings.string(for: "feedback.preview.private"))
                }
            }
            .font(.subheadline)
            .foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func screenshotImage(from report: FeedbackReport) -> UIImage? {
        report.screenshotData.flatMap(UIImage.init(data:))
    }

    private var footerBar: some View {
        VStack(spacing: 4) {
            Button {
                model.stopVoicePlayback()
                Task { await model.sendPreparedReport() }
            } label: {
                Group {
                    if model.isSendingPrepared {
                        ProgressView()
                            .tint(palette.onAccent)
                    } else {
                        Text(model.strings.string(for: "feedback.preview.send"))
                    }
                }
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(palette.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            }
            .buttonStyle(.plain)
            .disabled(model.isSendingPrepared)
            .accessibilityIdentifier("feedback.preview.send")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(palette.background)
    }
}
