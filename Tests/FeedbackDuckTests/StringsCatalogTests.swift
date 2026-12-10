@testable import FeedbackDuck
import Foundation
import Testing

@Suite("String Catalog")
struct StringsCatalogTests {
    private static let expectedStringKeys = [
        "feedback.row.title",
        "feedback.row.detail",
        "feedback.form.lead",
        "feedback.type.bug",
        "feedback.type.idea",
        "feedback.type.other",
        "feedback.form.title",
        "feedback.form.title_required",
        "feedback.form.title.placeholder",
        "feedback.form.message",
        "feedback.form.message.placeholder",
        "feedback.form.email",
        "feedback.form.email_required",
        "feedback.form.email.placeholder",
        "feedback.form.screenshot",
        "feedback.form.screenshot.detail",
        "feedback.form.screenshot.markup",
        "feedback.form.voice.mic",
        "feedback.form.voice.stop",
        "feedback.form.voice.permission_denied",
        "feedback.form.voice.attach",
        "feedback.form.voice.title",
        "feedback.form.voice.delete",
        "feedback.form.preview",
        "feedback.form.error.message_empty",
        "feedback.form.error.message_invalid",
        "feedback.form.error.message_too_long",
        "feedback.form.error.title_invalid",
        "feedback.form.error.title_too_long",
        "feedback.form.error.email_invalid",
        "feedback.form.error.required",
        "feedback.form.error.screenshot_invalid",
        "feedback.form.error.audio_invalid",
        "feedback.form.error.video_invalid",
        "feedback.form.error.too_large",
        "feedback.video.record",
        "feedback.video.stop",
        "feedback.video.recording",
        "feedback.video.title",
        "feedback.video.delete",
        "feedback.video.play",
        "feedback.video.note",
        "feedback.video.note_audio",
        "feedback.video.mic_active",
        "feedback.video.mic_muted_notice",
        "feedback.video.trim",
        "feedback.video.trim_needed",
        "feedback.video.error.declined",
        "feedback.video.error.unavailable",
        "feedback.video.error.failed",
        "feedback.video.error.too_short",
        "feedback.video.error.too_large",
        "feedback.editor.title",
        "feedback.editor.pen",
        "feedback.editor.box",
        "feedback.editor.hide",
        "feedback.editor.undo",
        "feedback.editor.hint",
        "feedback.editor.canvas",
        "feedback.footer.brand",
        "feedback.issue.field",
        "feedback.issue.value",
        "feedback.preview.github_link",
        "feedback.preview.github_note",
        "feedback.preview.title",
        "feedback.preview.lead",
        "feedback.preview.also_sent",
        "feedback.preview.os",
        "feedback.preview.app_version",
        "feedback.preview.language",
        "feedback.preview.screenshot",
        "feedback.preview.private",
        "feedback.preview.private_screenshot",
        "feedback.preview.voice_note",
        "feedback.preview.private_video",
        "feedback.preview.public",
        "feedback.preview.send",
        "feedback.draft.waiting",
        "feedback.draft.not_sent",
        "feedback.draft.sendNow",
        "feedback.draft.discard",
        "feedback.settings.shake",
        "feedback.settings.shake.detail",
        "feedback.settings.bubble",
        "feedback.settings.bubble.detail",
        "feedback.bubble.label",
        "feedback.common.done",
        "feedback.common.close",
        "feedback.common.back",
        "feedback.status.delivered.title",
        "feedback.status.delivered.body",
        "feedback.status.retry.title",
        "feedback.status.retry.body",
        "feedback.status.retry.body_unsaved",
        "feedback.status.rejected.title",
        "feedback.status.rejected.body",
        "feedback.status.tooLarge.title",
        "feedback.status.tooLarge.body",
        "feedback.status.disabled.title",
        "feedback.status.disabled.body",
        "feedback.status.mediaUnavailable.title",
        "feedback.status.mediaUnavailable.body",
        "feedback.status.unexpected.title",
        "feedback.status.unexpected.body",
        "feedback.status.edit",
        // swiftlint:disable:next trailing_comma
        "feedback.result.view_on_github",
    ]

    @Test("All API.md string keys exist in Localizable.xcstrings and overrides apply")
    func stringCatalogAndOverrides() {
        let strings = FeedbackDuckStrings(
            appName: "Demo",
            overrides: ["feedback.row.title": "Send note to {app}"]
        )

        for key in Self.expectedStringKeys {
            let bundled = Bundle.module.localizedString(forKey: key, value: "__MISSING__", table: nil)
            #expect(bundled != "__MISSING__", "Missing Localizable.xcstrings entry for \(key)")
        }

        #expect(strings.string(for: "feedback.row.title") == "Send note to Demo")
        #expect(strings.string(for: "feedback.type.bug") == "Bug")
        #expect(
            strings.string(for: "feedback.preview.private")
                == "Only the Demo team sees this. No photos, files, or other app data are sent."
        )
        #expect(
            strings.string(for: "feedback.preview.private_screenshot")
                == "Only the Demo team sees this. The screenshot is kept for 90 days."
        )
        #expect(
            strings.string(for: "feedback.form.error.screenshot_invalid")
                == "Remove the screenshot and try again."
        )
        #expect(
            strings.string(for: "feedback.form.error.audio_invalid")
                == "Remove the voice note and try again."
        )
        #expect(strings.string(for: "feedback.form.voice.attach") == "Attach my voice note")
        #expect(
            strings.string(for: "feedback.preview.voice_note")
                == "The voice note is kept for 90 days."
        )
        #expect(
            strings.string(for: "feedback.video.note")
                == "The video shows everything on the screen. It is kept for 90 days."
        )
        #expect(strings.string(for: "feedback.video.record") == "Record screen")
        #expect(
            strings.string(for: "feedback.preview.private_video")
                == "Only the Demo team sees this. The video is kept for 90 days."
        )
        #expect(
            strings.string(for: "feedback.draft.not_sent", replacements: ["{title}": "Crash"])
                == "\"Crash\". Not sent yet."
        )
    }
}
