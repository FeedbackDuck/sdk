import SwiftUI

struct FormTopBarView<Trailing: View>: View {
    let closeLabel: String
    let ink: Color
    let onClose: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    init(
        closeLabel: String,
        ink: Color,
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.closeLabel = closeLabel
        self.ink = ink
        self.onClose = onClose
        self.trailing = trailing
    }

    var body: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(ink)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(closeLabel)
            .accessibilityIdentifier("feedback.form.close")
            Spacer()
            trailing()
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 8)
    }
}

struct WaitingDraftPanelView: View {
    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.strings.string(for: "feedback.draft.waiting"))
                .font(theme.bodyFont.weight(.semibold))
                .foregroundStyle(palette.ink)
            if let subtitle = model.waitingDraftSubtitle() {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    Task { await model.sendWaitingDraft() }
                } label: {
                    Group {
                        if model.isSendingWaitingDraft {
                            ProgressView()
                                .tint(palette.onAccent)
                        } else {
                            Text(model.strings.string(for: "feedback.draft.sendNow"))
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                }
                .buttonStyle(.plain)
                .disabled(model.isSendingWaitingDraft)
                .accessibilityIdentifier("feedback.draft.sendNow")

                Button {
                    Task { await model.discardWaitingDraft() }
                } label: {
                    Text(model.strings.string(for: "feedback.draft.discard"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                }
                .buttonStyle(.plain)
                .disabled(model.isSendingWaitingDraft)
                .accessibilityIdentifier("feedback.draft.discard")
            }
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.draft.panel")
    }
}
