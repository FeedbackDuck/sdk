import SwiftUI

struct FeedbackDuckRootView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var model: FeedbackDuckFormModel

    let theme: FeedbackDuckTheme

    init(runtime: FeedbackDuckRuntime) {
        _model = State(initialValue: FeedbackDuckFormModel(runtime: runtime))
        theme = runtime.config.theme
    }

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        NavigationStack(path: $model.path) {
            Group {
                if let resultKind = model.resultKind {
                    FeedbackResultView(
                        model: model,
                        kind: resultKind,
                        theme: theme,
                        palette: palette
                    )
                } else {
                    FeedbackFormView(
                        model: model,
                        theme: theme,
                        palette: palette
                    )
                }
            }
            .navigationDestination(for: FeedbackRoute.self) { route in
                switch route {
                case .preview:
                    FeedbackPreviewView(
                        model: model,
                        theme: theme,
                        palette: palette
                    )
                case .editor:
                    FeedbackEditorView(
                        model: model,
                        theme: theme,
                        palette: palette
                    )
                }
            }
        }
        .tint(palette.accent)
        .task {
            await model.loadWaitingDraft()
        }
        .onChange(of: model.inFlightReportIds) { _, _ in
            Task { await model.loadWaitingDraft() }
        }
    }
}

// swiftlint:disable:next type_body_length
struct FeedbackFormView: View {
    private enum Field: Hashable {
        case title
        case message
        case email
    }

    @FocusState private var focusedField: Field?
    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(spacing: 0) {
            FormTopBarView(closeLabel: model.strings.string(for: "feedback.common.close"), ink: palette.ink) {
                model.close()
            } trailing: {
                if model.previewPlacement == .topBar {
                    topBarPreviewButton
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBlock
                    if model.waitingDraft != nil {
                        WaitingDraftPanelView(model: model, theme: theme, palette: palette)
                    }
                    if model.showsTypePicker {
                        typePicker
                    }
                    if model.fields.title != .off {
                        titleField
                    }
                    messageField
                    if model.hasVoiceNoteRow || model.voiceError != nil {
                        FeedbackFormVoiceSectionView(model: model, theme: theme, palette: palette)
                    }
                    if model.hasVideoRow || model.hasVideoNotice {
                        FeedbackFormVideoSectionView(model: model, theme: theme, palette: palette)
                    }
                    if model.canShowRecordButton, !model.hasVideoRow {
                        FeedbackRecordScreenButton(model: model, theme: theme, palette: palette)
                    }
                    if model.fields.email != .off {
                        emailField
                    }
                    if model.hasScreenshotRow {
                        FeedbackScreenshotSectionView(model: model, theme: theme, palette: palette)
                    }
                    formEnd
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(palette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(model.strings.string(for: "feedback.common.done")) {
                    dismissKeyboard()
                }
                .accessibilityIdentifier("feedback.keyboard.done")
            }
        }
        .onChange(of: model.path) { _, newPath in
            if !newPath.isEmpty {
                dismissKeyboard()
                model.stopVoicePlayback()
            }
        }
        .onDisappear {
            model.stopVoicePlayback()
            model.cancelVoiceRecording()
        }
    }

    private func dismissKeyboard() {
        focusedField = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.strings.string(for: "feedback.row.title"))
                .font(theme.titleFont)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(model.strings.string(for: "feedback.form.lead"))
                .font(theme.bodyFont)
                .foregroundStyle(palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private var typePicker: some View {
        HStack(spacing: 4) {
            ForEach(model.visibleTypes, id: \.kind) { option in
                let feedbackType = option.kind.feedbackType
                let isSelected = model.type == feedbackType
                Button {
                    model.type = feedbackType
                } label: {
                    VStack(spacing: 3) {
                        if let icon = option.icon, !icon.isEmpty {
                            Image(systemName: icon)
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(model.typeLabel(for: feedbackType))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(isSelected ? palette.ink : palette.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: max(0, theme.controlRadius - 3))
                            .fill(isSelected ? palette.surface : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: max(0, theme.controlRadius - 3))
                            .strokeBorder(isSelected ? palette.line : .clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.controlRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.form.type")
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: 8) {
            let key = model.fields.title == .required
                ? "feedback.form.title_required"
                : "feedback.form.title"
            let label = model.strings.string(for: key)
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)
            TextField(
                "",
                text: $model.title,
                prompt: Text(model.strings.string(for: "feedback.form.title.placeholder"))
                    .foregroundStyle(palette.muted)
            )
            .focused($focusedField, equals: .title)
            .font(theme.bodyFont)
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 15)
            .frame(minHeight: 54)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .overlay(
                RoundedRectangle(cornerRadius: theme.controlRadius)
                    .strokeBorder(model.titleError == nil ? palette.line : palette.danger, lineWidth: 1)
            )
            .accessibilityLabel(label)
            .accessibilityIdentifier("feedback.form.title")

            if let error = model.titleError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
            }
        }
    }

    private var messageField: some View {
        let messageBorder = (model.messageError != nil || model.bodySizeError != nil)
            ? palette.danger
            : palette.line
        return VStack(alignment: .leading, spacing: 8) {
            let label = model.strings.string(for: "feedback.form.message")
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)
            VStack(alignment: .leading, spacing: 6) {
                TextField(
                    "",
                    text: $model.message,
                    prompt: Text(model.strings.string(for: "feedback.form.message.placeholder"))
                        .foregroundStyle(palette.muted),
                    axis: .vertical
                )
                .focused($focusedField, equals: .message)
                .font(theme.bodyFont)
                .foregroundStyle(palette.ink)
                .lineLimit(5 ... 12)
                .frame(minHeight: model.canShowMicButton ? 106 : 120, alignment: .topLeading)
                .accessibilityLabel(label)
                .accessibilityIdentifier("feedback.form.message")

                if model.canShowMicButton {
                    FeedbackVoiceAccessoryBar(model: model, palette: palette)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 15)
            .frame(minHeight: 150, alignment: .topLeading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .overlay(
                RoundedRectangle(cornerRadius: theme.controlRadius)
                    .strokeBorder(messageBorder, lineWidth: 1)
            )

            if model.voicePermissionDenied {
                Text(model.strings.string(for: "feedback.form.voice.permission_denied"))
                    .font(.footnote)
                    .foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feedback.form.voice.permission_denied")
            }

            if let error = model.messageError ?? model.bodySizeError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
            }
        }
    }

    private var emailField: some View {
        VStack(alignment: .leading, spacing: 8) {
            let key = model.fields.email == .required
                ? "feedback.form.email_required"
                : "feedback.form.email"
            let label = model.strings.string(for: key)
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)
            TextField(
                "",
                text: $model.email,
                prompt: Text(model.strings.string(for: "feedback.form.email.placeholder"))
                    .foregroundStyle(palette.muted)
            )
            .focused($focusedField, equals: .email)
            .font(theme.bodyFont)
            .foregroundStyle(palette.ink)
            .keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 14)
            .padding(.vertical, 15)
            .frame(minHeight: 54)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .overlay(
                RoundedRectangle(cornerRadius: theme.controlRadius)
                    .strokeBorder(model.emailError == nil ? palette.line : palette.danger, lineWidth: 1)
            )
            .accessibilityLabel(label)
            .accessibilityIdentifier("feedback.form.email")

            if let error = model.emailError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
            }
        }
    }

    /// The end of the scroll content. Nothing is pinned, so the keyboard never covers a field.
    private var formEnd: some View {
        VStack(spacing: 12) {
            if model.previewPlacement == .inline {
                inlinePreviewButton
            }
            if model.branding {
                BrandingFooterView(
                    text: model.strings.string(for: "feedback.footer.brand"),
                    theme: theme,
                    mutedColor: palette.muted
                )
            }
        }
        .padding(.top, 8)
    }

    private func preview() {
        dismissKeyboard()
        Task { await model.validateAndPreparePreview() }
    }

    private var inlinePreviewButton: some View {
        Button(action: preview) {
            Group {
                if model.isEncodingScreenshot {
                    ProgressView()
                        .tint(palette.onAccent)
                } else {
                    Text(model.strings.string(for: "feedback.form.preview"))
                }
            }
            .font(theme.bodyFont.weight(.semibold))
            .foregroundStyle(palette.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(palette.accent, in: RoundedRectangle(cornerRadius: theme.controlRadius))
            .compositingGroup()
            .opacity(model.canPreview ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!model.canPreview)
        .accessibilityIdentifier("feedback.form.preview")
    }

    private var topBarPreviewButton: some View {
        Button(action: preview) {
            Group {
                if model.isEncodingScreenshot {
                    ProgressView()
                        .tint(palette.accent)
                } else {
                    Text(model.strings.string(for: "feedback.form.preview"))
                }
            }
            .font(theme.bodyFont.weight(.semibold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(model.canPreview ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!model.canPreview)
        .accessibilityIdentifier("feedback.form.preview")
    }
}
