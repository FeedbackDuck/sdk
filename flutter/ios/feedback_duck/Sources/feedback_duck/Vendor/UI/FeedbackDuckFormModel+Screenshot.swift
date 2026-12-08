import Foundation
import UIKit

extension FeedbackDuckFormModel {
    func openEditor() {
        guard hasScreenshotRow, canMarkupScreenshot, editableImage != nil else { return }
        editorError = nil
        path.append(.editor)
    }

    func applyEditorChanges(marks: [ScreenshotMark], burnedCGImage: CGImage, jpegData: Data) {
        screenshotMarks = marks
        attachedScreenshotData = jpegData
        editedPreviewImage = UIImage(cgImage: burnedCGImage, scale: 1.0, orientation: .up)
        isScreenshotAttached = true
        screenshotError = nil
        editorError = nil
    }

    @discardableResult
    func commitEditorMarks(
        _ marks: [ScreenshotMark],
        encode: @escaping @Sendable (CGImage, [ScreenshotMark]) async -> BurnedScreenshot? = { cgImage, marks in
            await FeedbackDuckScreenshotEncoder.burnAndEncode(cgImage: cgImage, marks: marks)
        }
    ) async -> Bool {
        editorError = nil
        guard let sourceCG = editableImage?.cgImage else {
            editorError = strings.string(for: "feedback.form.error.screenshot_invalid")
            return false
        }
        isEncodingScreenshot = true
        let burned = await encode(sourceCG, marks)
        isEncodingScreenshot = false
        guard !Task.isCancelled else { return false }
        guard let burned else {
            editorError = strings.string(for: "feedback.form.error.screenshot_invalid")
            return false
        }
        applyEditorChanges(marks: marks, burnedCGImage: burned.cgImage, jpegData: burned.jpegData)
        return true
    }

    func prepareScreenshotDataForPreview() async -> Data? {
        guard screenshotsEnabled, isScreenshotAttached else { return nil }
        if let existing = attachedScreenshotData {
            return existing
        }
        guard let sourceCG = editableImage?.cgImage else { return nil }
        isEncodingScreenshot = true
        let burned = await FeedbackDuckScreenshotEncoder.burnAndEncode(
            cgImage: sourceCG,
            marks: screenshotMarks
        )
        isEncodingScreenshot = false
        guard let burned else {
            screenshotError = strings.string(for: "feedback.form.error.screenshot_invalid")
            return nil
        }
        attachedScreenshotData = burned.jpegData
        editedPreviewImage = UIImage(cgImage: burned.cgImage, scale: 1.0, orientation: .up)
        return burned.jpegData
    }

    func restoreScreenshotForEdit(from report: FeedbackReport) {
        guard
            screenshotsEnabled,
            let data = report.screenshotData,
            let image = UIImage(data: data)
        else {
            capturedScreenshot = nil
            attachedScreenshotData = nil
            editedPreviewImage = nil
            isScreenshotAttached = false
            screenshotMarks = []
            editorError = nil
            return
        }
        capturedScreenshot = image
        attachedScreenshotData = data
        editedPreviewImage = image
        isScreenshotAttached = true
        screenshotMarks = []
        editorError = nil
    }

    func editAfterFailure() {
        if let report = lastSentReport ?? waitingDraft {
            type = report.type
            title = fields.title == .off ? "" : (report.title ?? "")
            message = report.message
            email = (isPublicRepo || fields.email == .off) ? "" : (report.email ?? "")
            voiceNote = isPublicRepo ? nil : report.voiceNote
            dictated = !isPublicRepo && (report.dictated == true || report.voiceNote?.dictated == true)
            recordedVideoClip = isPublicRepo ? nil : report.videoClip
            videoNeedsTrim = false
            videoThumbnail = nil
            restoreScreenshotForEdit(from: report)
        }
        clearAllErrors()
        switch activeResult {
        case .tooLarge:
            bodySizeError = strings.string(for: "feedback.form.error.too_large")
        case let .rejected(field):
            applyRejectedFieldError(field)
        default:
            break
        }
        activeResult = nil
        path = []
    }

    private func applyRejectedFieldError(_ field: String?) {
        switch field {
        case "title":
            titleError = strings.string(for: "feedback.form.error.title_invalid")
        case "email":
            emailError = strings.string(for: "feedback.form.error.email_invalid")
        case "message":
            messageError = strings.string(for: "feedback.form.error.message_invalid")
        case "screenshot":
            screenshotError = strings.string(for: "feedback.form.error.screenshot_invalid")
        case "audio":
            voiceError = strings.string(for: "feedback.form.error.audio_invalid")
        case "video":
            videoError = strings.string(for: "feedback.form.error.video_invalid")
        default:
            break
        }
    }

    func dropScreenshotState() {
        capturedScreenshot = nil
        editedPreviewImage = nil
        attachedScreenshotData = nil
        screenshotMarks = []
        isScreenshotAttached = false
        screenshotError = nil
        editorError = nil
        resetVoiceState()
        resetVideoState(discardTemporaryFile: true)
        clearCapturedScreenshot()
    }
}
