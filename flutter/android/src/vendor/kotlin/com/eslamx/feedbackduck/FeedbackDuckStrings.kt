package com.eslamx.feedbackduck

import android.content.Context
import androidx.compose.runtime.staticCompositionLocalOf
import java.util.Locale

/**
 * Resolves SDK strings. Lookup order: app override map, merged app resource with the
 * same name, SDK default resource, then the key itself.
 */
internal class FeedbackDuckStrings(
    private val context: Context,
    private val appName: String,
    private val overrides: Map<String, String>,
) {
    /** Returns one string with `{app}` and positional format arguments applied. */
    fun get(key: String, vararg args: Any): String {
        val template = overrides[key]
            ?: resourceIds[key]?.let { context.getString(it) }
            ?: key
        var result = template.replace("{app}", appName)
        if (args.isNotEmpty() && result.contains('%')) {
            result = String.format(Locale.getDefault(), result, *args)
        }
        return result
    }

    /** Resolves a string by its merged resource id. Used by the composable shim. */
    fun getByResourceId(id: Int, vararg args: Any): String {
        val key = resourceKeys[id] ?: return ""
        return get(key, *args)
    }

    /** A type label from the SDK keys. */
    fun typeLabel(kind: FeedbackDuckTypeKind): String = when (kind) {
        FeedbackDuckTypeKind.Bug -> get("feedback.type.bug")
        FeedbackDuckTypeKind.Idea -> get("feedback.type.idea")
        FeedbackDuckTypeKind.Other -> get("feedback.type.other")
    }

    private companion object {
        val resourceIds: Map<String, Int> = mapOf(
            "feedback.row.title" to R.string.feedback_row_title,
            "feedback.row.detail" to R.string.feedback_row_detail,
            "feedback.form.lead" to R.string.feedback_form_lead,
            "feedback.type.bug" to R.string.feedback_type_bug,
            "feedback.type.idea" to R.string.feedback_type_idea,
            "feedback.type.other" to R.string.feedback_type_other,
            "feedback.form.title" to R.string.feedback_form_title,
            "feedback.form.title_required" to R.string.feedback_form_title_required,
            "feedback.form.title.placeholder" to R.string.feedback_form_title_placeholder,
            "feedback.form.message" to R.string.feedback_form_message,
            "feedback.form.message.placeholder" to R.string.feedback_form_message_placeholder,
            "feedback.form.email" to R.string.feedback_form_email,
            "feedback.form.email_required" to R.string.feedback_form_email_required,
            "feedback.form.email.placeholder" to R.string.feedback_form_email_placeholder,
            "feedback.form.preview" to R.string.feedback_form_preview,
            "feedback.form.error.message_empty" to R.string.feedback_form_error_message_empty,
            "feedback.form.error.message_invalid" to R.string.feedback_form_error_message_invalid,
            "feedback.form.error.message_too_long" to R.string.feedback_form_error_message_too_long,
            "feedback.form.error.title_invalid" to R.string.feedback_form_error_title_invalid,
            "feedback.form.error.title_too_long" to R.string.feedback_form_error_title_too_long,
            "feedback.form.error.email_invalid" to R.string.feedback_form_error_email_invalid,
            "feedback.form.error.required" to R.string.feedback_form_error_required,
            "feedback.form.error.too_large" to R.string.feedback_form_error_too_large,
            "feedback.form.screenshot" to R.string.feedback_form_screenshot,
            "feedback.form.screenshot.detail" to R.string.feedback_form_screenshot_detail,
            "feedback.form.screenshot.markup" to R.string.feedback_form_screenshot_markup,
            "feedback.form.error.screenshot_invalid" to R.string.feedback_form_error_screenshot_invalid,
            "feedback.form.voice.mic" to R.string.feedback_form_voice_mic,
            "feedback.form.voice.stop" to R.string.feedback_form_voice_stop,
            "feedback.form.voice.permission_denied" to R.string.feedback_form_voice_permission_denied,
            "feedback.form.voice.attach" to R.string.feedback_form_voice_attach,
            "feedback.form.voice.title" to R.string.feedback_form_voice_title,
            "feedback.form.voice.delete" to R.string.feedback_form_voice_delete,
            "feedback.form.error.audio_invalid" to R.string.feedback_form_error_audio_invalid,
            "feedback.form.video.record" to R.string.feedback_form_video_record,
            "feedback.form.video.title" to R.string.feedback_form_video_title,
            "feedback.form.video.delete" to R.string.feedback_form_video_delete,
            "feedback.form.video.play" to R.string.feedback_form_video_play,
            "feedback.form.video.trim" to R.string.feedback_form_video_trim,
            "feedback.form.video.notice.short" to R.string.feedback_form_video_notice_short,
            "feedback.form.video.notice.failed" to R.string.feedback_form_video_notice_failed,
            "feedback.form.video.notice.large" to R.string.feedback_form_video_notice_large,
            "feedback.form.video.notice.needs_text" to R.string.feedback_form_video_notice_needs_text,
            "feedback.video.mic_muted_notice" to R.string.feedback_form_video_notice_mic_muted,
            "feedback.form.error.video_invalid" to R.string.feedback_form_error_video_invalid,
            "feedback.video.stop" to R.string.feedback_video_stop,
            "feedback.video.recording" to R.string.feedback_video_recording,
            "feedback.video.mic_active" to R.string.feedback_video_mic_active,
            "feedback.video.bubble_action" to R.string.feedback_video_bubble_action,
            "feedback.preview.video_note" to R.string.feedback_preview_video_note,
            "feedback.video.note_audio" to R.string.feedback_preview_video_note_audio,
            "feedback.preview.title" to R.string.feedback_preview_title,
            "feedback.preview.lead" to R.string.feedback_preview_lead,
            "feedback.preview.also_sent" to R.string.feedback_preview_also_sent,
            "feedback.preview.os" to R.string.feedback_preview_os,
            "feedback.preview.app_version" to R.string.feedback_preview_app_version,
            "feedback.preview.language" to R.string.feedback_preview_language,
            "feedback.preview.private" to R.string.feedback_preview_private,
            "feedback.preview.private_screenshot" to R.string.feedback_preview_private_screenshot,
            "feedback.preview.voice_note" to R.string.feedback_preview_voice_note,
            "feedback.preview.public" to R.string.feedback_preview_public,
            "feedback.preview.github_link" to R.string.feedback_preview_github_link,
            "feedback.preview.github_note" to R.string.feedback_preview_github_note,
            "feedback.preview.screenshot" to R.string.feedback_preview_screenshot,
            "feedback.preview.send" to R.string.feedback_preview_send,
            "feedback.draft.waiting" to R.string.feedback_draft_waiting,
            "feedback.draft.not_sent" to R.string.feedback_draft_not_sent,
            "feedback.draft.sendNow" to R.string.feedback_draft_send_now,
            "feedback.draft.discard" to R.string.feedback_draft_discard,
            "feedback.settings.shake" to R.string.feedback_settings_shake,
            "feedback.settings.shake.detail" to R.string.feedback_settings_shake_detail,
            "feedback.settings.bubble" to R.string.feedback_settings_bubble,
            "feedback.settings.bubble.detail" to R.string.feedback_settings_bubble_detail,
            "feedback.bubble.label" to R.string.feedback_bubble_label,
            "feedback.common.done" to R.string.feedback_common_done,
            "feedback.common.close" to R.string.feedback_common_close,
            "feedback.common.back" to R.string.feedback_common_back,
            "feedback.status.delivered.title" to R.string.feedback_status_delivered_title,
            "feedback.status.delivered.body" to R.string.feedback_status_delivered_body,
            "feedback.status.retry.title" to R.string.feedback_status_retry_title,
            "feedback.status.retry.body" to R.string.feedback_status_retry_body,
            "feedback.status.retry.body_unsaved" to R.string.feedback_status_retry_body_unsaved,
            "feedback.status.rejected.title" to R.string.feedback_status_rejected_title,
            "feedback.status.rejected.body" to R.string.feedback_status_rejected_body,
            "feedback.status.tooLarge.title" to R.string.feedback_status_too_large_title,
            "feedback.status.tooLarge.body" to R.string.feedback_status_too_large_body,
            "feedback.status.disabled.title" to R.string.feedback_status_disabled_title,
            "feedback.status.disabled.body" to R.string.feedback_status_disabled_body,
            "feedback.status.unexpected.title" to R.string.feedback_status_unexpected_title,
            "feedback.status.unexpected.body" to R.string.feedback_status_unexpected_body,
            "feedback.status.edit" to R.string.feedback_status_edit,
            "feedback.result.view_on_github" to R.string.feedback_result_view_on_github,
            "feedback.issue.field" to R.string.feedback_issue_field,
            "feedback.issue.value" to R.string.feedback_issue_value,
            "feedback.editor.title" to R.string.feedback_editor_title,
            "feedback.editor.pen" to R.string.feedback_editor_pen,
            "feedback.editor.box" to R.string.feedback_editor_box,
            "feedback.editor.hide" to R.string.feedback_editor_hide,
            "feedback.editor.undo" to R.string.feedback_editor_undo,
            "feedback.editor.hint" to R.string.feedback_editor_hint,
            "feedback.editor.canvas" to R.string.feedback_editor_canvas,
            "feedback.footer.brand" to R.string.feedback_footer_brand,
        )

        val resourceKeys: Map<Int, String> = resourceIds.entries.associate { (key, id) -> id to key }
    }
}

internal val LocalFeedbackDuckStrings = staticCompositionLocalOf<FeedbackDuckStrings> {
    error("FeedbackDuckStrings is not provided.")
}