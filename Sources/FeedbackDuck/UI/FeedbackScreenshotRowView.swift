import SwiftUI

struct FeedbackScreenshotSectionView: View {
    @Bindable var model: FeedbackDuckFormModel
    let theme: FeedbackDuckTheme
    let palette: FeedbackDuckPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            screenshotCard
            if model.isScreenshotAttached, model.canMarkupScreenshot {
                Button {
                    model.openEditor()
                } label: {
                    Text(model.strings.string(for: "feedback.form.screenshot.markup"))
                        .font(theme.bodyFont.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.controlRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: theme.controlRadius)
                                .strokeBorder(palette.line, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("feedback.form.screenshot.markup")
            }
            if let error = model.screenshotError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(palette.danger)
            }
        }
    }

    private var screenshotCard: some View {
        let title = model.strings.string(for: "feedback.form.screenshot")
        let detail = model.strings.string(for: "feedback.form.screenshot.detail")
        return Toggle(isOn: $model.isScreenshotAttached) {
            HStack(spacing: 12) {
                screenshotThumbnail
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                model.isScreenshotAttached.toggle()
            }
        }
        .tint(palette.accent)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.inset, in: RoundedRectangle(cornerRadius: theme.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityIdentifier("feedback.form.screenshot")
    }

    private var screenshotThumbnail: some View {
        Group {
            if let thumb = model.thumbnailImage {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
            } else {
                palette.background
            }
        }
        .frame(width: 56, height: 100)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(palette.line, lineWidth: 1)
        )
        .accessibilityHidden(true)
        .accessibilityIdentifier("feedback.form.screenshot.thumb")
    }
}
