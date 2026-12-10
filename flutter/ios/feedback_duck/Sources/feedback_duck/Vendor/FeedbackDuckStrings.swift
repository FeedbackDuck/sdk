import Foundation

/// Resolves localized strings from `config.strings` overrides, then the SDK resource bundle.
struct FeedbackDuckStrings: Sendable {
    private static let missingSentinel = "__FEEDBACK_DUCK_MISSING_STRING__"

    let appName: String
    let overrides: [String: String]
    let appBundle: Bundle

    init(appName: String, overrides: [String: String] = [:], appBundle: Bundle = .main) {
        self.appName = appName
        self.overrides = overrides
        self.appBundle = appBundle
    }

    func string(for key: String, replacements: [String: String] = [:]) -> String {
        // Lookup order: app override map, app Localizable, SDK bundle, English fallback.
        let template: String
        if let override = overrides[key] {
            template = override
        } else {
            let appLocalized = appBundle.localizedString(
                forKey: key,
                value: Self.missingSentinel,
                table: nil
            )
            if appLocalized != Self.missingSentinel {
                template = appLocalized
            } else {
                let bundled = FeedbackDuckBundle.resources.localizedString(
                    forKey: key,
                    value: Self.missingSentinel,
                    table: nil
                )
                template = bundled != Self.missingSentinel
                    ? bundled
                    : (Self.englishFallbacks[key] ?? key)
            }
        }

        var result = template.replacingOccurrences(of: "{app}", with: appName)
        for (placeholder, value) in replacements {
            result = result.replacingOccurrences(of: placeholder, with: value)
        }
        return result
    }

    func label(for type: FeedbackType) -> String {
        switch type {
        case .bug:
            string(for: "feedback.type.bug")
        case .idea:
            string(for: "feedback.type.idea")
        case .other:
            string(for: "feedback.type.other")
        }
    }

    func label(for kind: FeedbackDuckTypeKind) -> String {
        switch kind {
        case .bug:
            string(for: "feedback.type.bug")
        case .idea:
            string(for: "feedback.type.idea")
        case .other:
            string(for: "feedback.type.other")
        }
    }

    func errorMessage(for error: FeedbackDuckValidationError) -> String? {
        switch error {
        case .messageEmpty:
            string(for: "feedback.form.error.message_empty")
        case .messageTooLong:
            string(for: "feedback.form.error.message_too_long")
        case .titleTooLong:
            string(for: "feedback.form.error.title_too_long")
        case .emailInvalid:
            string(for: "feedback.form.error.email_invalid")
        case .bodyTooLarge:
            string(for: "feedback.form.error.too_large")
        case .screenshotTooLarge:
            string(for: "feedback.form.error.screenshot_invalid")
        case .audioTooLarge, .audioTooLong, .audioInvalid:
            string(for: "feedback.form.error.audio_invalid")
        case .videoTooLarge, .videoInvalid:
            string(for: "feedback.form.error.video_invalid")
        case .appIdInvalid, .diagnosticsTooLong:
            string(for: "feedback.status.unexpected.body")
        }
    }

    private static let englishFallbacks: [String: String] = [
        "feedback.row.title": "Send feedback",
        "feedback.row.detail": "Report a problem or share an idea",
        "feedback.form.lead": "Tell us what went wrong or what would help. We read every note.",
        "feedback.type.bug": "Bug",
        "feedback.type.idea": "Idea",
        "feedback.type.other": "Other",
        "feedback.form.title": "Title (optional)",
        "feedback.form.title.placeholder": "A few words",
        "feedback.form.message": "What happened?",
        "feedback.form.message.placeholder": "Tell us in your own words",
        "feedback.form.email": "Email (optional)",
        "feedback.form.email.placeholder": "For a reply",
        "feedback.form.screenshot": "Attach screenshot",
        "feedback.form.screenshot.detail": "Of the screen you were on. You can hide private parts.",
        "feedback.form.screenshot.markup": "Mark up",
        "feedback.form.voice.mic": "Record voice note",
        "feedback.form.voice.stop": "Stop recording",
        "feedback.form.voice.permission_denied": "Microphone access is off. You can still type your note.",
        "feedback.form.voice.attach": "Attach my voice note",
        "feedback.form.voice.title": "Voice note",
        "feedback.form.voice.delete": "Delete",
        "feedback.form.preview": "Preview",
        "feedback.form.error.message_empty": "Write a few words first.",
        "feedback.form.error.message_invalid": "Check this field.",
        "feedback.form.error.message_too_long": "Make it shorter. The limit is 5000 characters.",
        "feedback.form.error.title_invalid": "Check this field.",
        "feedback.form.error.title_too_long": "Make the title shorter. The limit is 120 characters.",
        "feedback.form.error.email_invalid": "Check the email address.",
        "feedback.form.error.screenshot_invalid": "Remove the screenshot and try again.",
        "feedback.form.error.audio_invalid": "Remove the voice note and try again.",
        "feedback.form.error.video_invalid": "Remove the video and try again.",
        "feedback.form.error.required": "This field is required.",
        "feedback.form.error.too_large": "Your note is too long. Make it shorter.",
        "feedback.form.title_required": "Title",
        "feedback.form.email_required": "Email",
        "feedback.editor.title": "Mark up",
        "feedback.editor.pen": "Pen",
        "feedback.editor.box": "Box",
        "feedback.editor.hide": "Hide",
        "feedback.editor.undo": "Undo",
        "feedback.editor.hint": "Hide covers private parts in black before the image leaves this phone.",
        "feedback.editor.canvas": "Screenshot. Drag to mark it.",
        "feedback.footer.brand": "Sent with Feedback Duck",
        "feedback.preview.title": "Preview",
        "feedback.preview.lead": "This is everything we receive.",
        "feedback.preview.also_sent": "Also sent",
        "feedback.preview.os": "Phone system",
        "feedback.preview.app_version": "App version",
        "feedback.preview.language": "Language",
        "feedback.preview.screenshot": "Screenshot",
        "feedback.preview.private": "Only the {app} team sees this. No photos, files, or other app data are sent.",
        "feedback.preview.private_screenshot":
            "Only the {app} team sees this. The screenshot is kept for 90 days.",
        "feedback.preview.voice_note": "The voice note is kept for 90 days.",
        "feedback.preview.private_video":
            "Only the {app} team sees this. The video is kept for 90 days.",
        "feedback.video.record": "Record screen",
        "feedback.video.stop": "Stop recording",
        "feedback.video.recording": "Recording the screen",
        "feedback.video.title": "Screen video",
        "feedback.video.delete": "Delete",
        "feedback.video.play": "Play video",
        "feedback.video.note": "The video shows everything on the screen. It is kept for 90 days.",
        "feedback.video.note_audio":
            "The video shows everything on the screen and includes your microphone audio. It is kept for 90 days.",
        "feedback.video.mic_active": "Microphone on",
        "feedback.video.mic_muted_notice": "Microphone access is off. Recorded without sound.",
        "feedback.video.trim": "Trim to the last 20 s",
        "feedback.video.trim_needed": "This video is too large. Trim it to the last 20 seconds.",
        "feedback.video.error.declined": "Screen recording was not allowed. You can try again.",
        "feedback.video.error.unavailable": "Screen recording is not available right now.",
        "feedback.video.error.failed": "The screen recording failed. Try again.",
        "feedback.video.error.too_short": "The video was too short. Record at least 1 second.",
        "feedback.video.error.too_large": "The video is still too large. Try a shorter recording.",
        "feedback.preview.public": "This will be posted publicly on GitHub. Do not include private data.",
        "feedback.preview.github_link": "Post with my GitHub account",
        "feedback.preview.github_note": "The screenshot is not included.",
        "feedback.preview.send": "Send",
        "feedback.draft.waiting": "One note is waiting",
        "feedback.draft.not_sent": "\"{title}\". Not sent yet.",
        "feedback.draft.sendNow": "Send now",
        "feedback.draft.discard": "Discard",
        "feedback.settings.shake": "Shake to send feedback",
        "feedback.settings.shake.detail": "Shake your phone on any screen to open Send feedback.",
        "feedback.settings.bubble": "Show feedback button",
        "feedback.settings.bubble.detail": "A small button that floats over every screen.",
        "feedback.bubble.label": "Send feedback",
        "feedback.common.done": "Done",
        "feedback.common.close": "Close",
        "feedback.common.back": "Back",
        "feedback.status.delivered.title": "Sent. Thank you.",
        "feedback.status.delivered.body": "We read every note. If you added your email, we may write back.",
        "feedback.status.retry.title": "Not sent yet",
        "feedback.status.retry.body":
            "Your note is saved on this phone. {app} tries again the next time you open it.",
        "feedback.status.retry.body_unsaved":
            "Not sent. We could not save your note on this phone. Copy it before you close this page.",
        "feedback.status.rejected.title": "Not sent",
        "feedback.status.rejected.body": "Something in your note was not accepted. Check it and try again.",
        "feedback.status.tooLarge.title": "Not sent",
        "feedback.status.tooLarge.body": "Your note is too long. Make it shorter and try again.",
        "feedback.status.disabled.title": "Not sent",
        "feedback.status.disabled.body": "Feedback is turned off for this version of {app}.",
        "feedback.status.mediaUnavailable.title": "Not sent",
        "feedback.status.mediaUnavailable.body":
            "This app can't receive attachments right now. Remove them and send again.",
        "feedback.status.unexpected.title": "Not sent",
        "feedback.status.unexpected.body": "Something went wrong. Try again later.",
        "feedback.status.edit": "Edit",
        "feedback.result.view_on_github": "View on GitHub",
        "feedback.issue.field": "Field",
        // swiftlint:disable:next trailing_comma
        "feedback.issue.value": "Value",
    ]
}
