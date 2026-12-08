import SwiftUI

struct FeedbackResultView: View {
    @Bindable var model: FeedbackDuckFormModel
    let kind: FeedbackResultKind
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Spacer(minLength: 48)
                    iconBadge
                    Text(model.strings.string(for: "\(kind.keyPrefix).title"))
                        .font(theme.titleFont)
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("feedback.result.title")
                    Text(bodyText)
                        .font(theme.bodyFont)
                        .foregroundStyle(palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if isUnsavedRetry, let message = model.lastSentReport?.message {
                        Text(message)
                            .font(theme.bodyFont)
                            .foregroundStyle(palette.ink)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
                            .accessibilityIdentifier("feedback.result.unsavedMessage")
                    }
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 48)
            }
            footerBar
        }
        .background(palette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.status")
    }

    private var isUnsavedRetry: Bool {
        kind == .retry && !model.isLastDraftSaved
    }

    private var bodyText: String {
        if isUnsavedRetry {
            return model.strings.string(for: "feedback.status.retry.body_unsaved")
        }
        return model.strings.string(for: "\(kind.keyPrefix).body")
    }

    private var iconBadge: some View {
        RoundedRectangle(cornerRadius: max(theme.cardRadius, 16))
            .fill(palette.inset)
            .frame(width: 64, height: 64)
            .overlay {
                Image(systemName: symbolName)
                    .font(.title.weight(.medium))
                    .foregroundStyle(palette.ink)
            }
    }

    private var symbolName: String {
        switch kind {
        case .delivered:
            "checkmark"
        case .retry:
            "clock"
        case .rejected, .tooLarge, .disabled, .mediaUnavailable, .unexpected:
            "exclamationmark.circle"
        }
    }

    private var footerBar: some View {
        VStack(spacing: 4) {
            Button {
                model.handleResultDone()
            } label: {
                Text(model.strings.string(for: "feedback.common.done"))
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            }
            .buttonStyle(.plain)
            .disabled(model.isSendingResult)
            .accessibilityIdentifier("feedback.result.done")

            if let secondaryAction = model.secondaryAction {
                Button {
                    Task { await model.handleResultSecondary() }
                } label: {
                    Group {
                        if model.isSendingResult, secondaryAction == .sendNow {
                            ProgressView()
                                .tint(palette.ink)
                        } else {
                            Text(secondaryTitle(for: secondaryAction))
                        }
                    }
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(secondaryAction == .discard ? palette.danger : palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSendingResult)
                .accessibilityIdentifier("feedback.result.secondary")
            }

            if kind == .delivered, let issueURL = model.deliveredIssueURL {
                Link(destination: issueURL) {
                    HStack(spacing: 6) {
                        Text(model.strings.string(for: "feedback.result.view_on_github"))
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                    }
                    .font(theme.bodyFont.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("feedback.result.github")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 20)
        .background(palette.background)
    }

    private func secondaryTitle(for action: FeedbackResultSecondaryAction) -> String {
        switch action {
        case .sendNow:
            model.strings.string(for: "feedback.draft.sendNow")
        case .edit:
            model.strings.string(for: "feedback.status.edit")
        case .discard:
            model.strings.string(for: "feedback.draft.discard")
        }
    }
}
