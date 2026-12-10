package com.eslamx.feedbackduck

import java.io.File

/** Wire values for the feedback type. The server rejects unknown values. */
internal enum class FeedbackType(val wire: String) {
    BUG("bug"),
    IDEA("idea"),
    OTHER("other"),
}

/** Media kinds. Declaration order is the wire order: screenshot, audio, video. */
internal enum class MediaKind(val wire: String, val contentType: String) {
    SCREENSHOT("screenshot", "image/jpeg"),
    AUDIO("audio", "audio/mp4"),
    VIDEO("video", "video/mp4"),
}

/** Contract limits. The server enforces the same values. */
internal object FeedbackLimits {
    const val VERSION = 2
    const val MAX_APP_ID = 64
    const val MAX_MESSAGE = 5000
    const val MAX_TITLE = 120
    const val MAX_EMAIL = 254
    const val MAX_DIAGNOSTIC = 32
    const val MAX_LOCALE = 35
    const val MAX_BODY_BYTES = 16384
    const val MAX_SCREENSHOT_BYTES = 460_800
    const val MAX_SCREENSHOT_SIDE = 2048
    const val MAX_AUDIO_BYTES = 524_288
    const val MAX_AUDIO_DURATION_MS = 120_000
    const val MAX_VIDEO_BYTES = 4_194_304
    const val MAX_VIDEO_DURATION_MS = 30_000
    const val CAPTURE_MAX_LONG_SIDE = 1600
    const val MAX_DRAFT_LABEL = 40
    const val PLATFORM_ANDROID = "android"
    const val UNKNOWN = "unknown"

    /** Length limits count code points, the same as JSON Schema. */
    fun codePointCount(value: String): Int = value.codePointCount(0, value.length)

    /** Trim whitespace, newlines, and U+FEFF at both ends. */
    fun trimEdges(value: String): String = value.trimFeedbackEdges()

    /** Clamp to a code point limit. Never split a surrogate pair. */
    fun clamp(value: String, maxLength: Int): String {
        if (codePointCount(value) <= maxLength) return value
        val end = value.offsetByCodePoints(0, maxLength)
        return value.substring(0, end)
    }
}

/** Trim whitespace, newlines, non-breaking spaces, and U+FEFF at both ends. */
internal fun String.trimFeedbackEdges(): String {
    var start = 0
    var end = length
    while (start < end && this[start].isFeedbackEdgeSpace()) start += 1
    while (end > start && this[end - 1].isFeedbackEdgeSpace()) end -= 1
    return substring(start, end)
}

private fun Char.isFeedbackEdgeSpace(): Boolean =
    isWhitespace() || Character.isSpaceChar(this) || this == '\uFEFF'

/** Technical context for one report. It never contains a device ID or a device model. */
internal data class FeedbackDiagnostics(
    val osVersion: String,
    val appVersion: String,
    val build: String,
    val locale: String,
    val platform: String = FeedbackLimits.PLATFORM_ANDROID,
) {
    /** A copy with every field clamped and every empty field replaced by "unknown". */
    fun clamped(): FeedbackDiagnostics = FeedbackDiagnostics(
        osVersion = clampField(osVersion, FeedbackLimits.MAX_DIAGNOSTIC),
        appVersion = clampField(appVersion, FeedbackLimits.MAX_DIAGNOSTIC),
        build = clampField(build, FeedbackLimits.MAX_DIAGNOSTIC),
        locale = clampField(locale, FeedbackLimits.MAX_LOCALE),
        platform = clampField(platform, FeedbackLimits.MAX_DIAGNOSTIC),
    )

    private fun clampField(value: String, limit: Int): String {
        val clean = value.trimFeedbackEdges()
        if (clean.isEmpty()) return FeedbackLimits.UNKNOWN
        return FeedbackLimits.clamp(clean, limit)
    }
}

/** One recorded voice note attached to a report. */
internal class VoiceNote(
    val m4aBytes: ByteArray,
    val durationMs: Int,
    val dictated: Boolean,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (
            other is VoiceNote &&
                m4aBytes.contentEquals(other.m4aBytes) &&
                durationMs == other.durationMs &&
                dictated == other.dictated
            )

    override fun hashCode(): Int {
        var result = m4aBytes.contentHashCode()
        result = 31 * result + durationMs
        result = 31 * result + dictated.hashCode()
        return result
    }
}

/**
 * One recorded video clip attached to a report. The bytes stay in [file] and the upload
 * streams them, so a clip never sits in memory. The clip is not part of the report JSON.
 */
internal class VideoClip(
    val file: File,
    val durationMs: Long,
    val sizeBytes: Long,
    val hasAudio: Boolean = false,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (
            other is VideoClip &&
                file == other.file &&
                durationMs == other.durationMs &&
                sizeBytes == other.sizeBytes &&
                hasAudio == other.hasAudio
            )

    override fun hashCode(): Int {
        var result = file.hashCode()
        result = 31 * result + durationMs.hashCode()
        result = 31 * result + sizeBytes.hashCode()
        result = 31 * result + hasAudio.hashCode()
        return result
    }
}

/** One feedback report. The wire form is [toJson] (excludes [screenshotBytes], [voiceNote], [videoClip]). */
internal data class FeedbackReport(
    val appId: String,
    val reportId: String,
    val installId: String,
    val type: FeedbackType,
    val message: String,
    val title: String? = null,
    val email: String? = null,
    val diagnostics: FeedbackDiagnostics,
    val dictated: Boolean? = null,
    val screenshotBytes: ByteArray? = null,
    val voiceNote: VoiceNote? = null,
    val videoClip: VideoClip? = null,
) {
    /** Trim text and drop empty optional values. Call this before you save or send. */
    fun normalized(): FeedbackReport = copy(
        message = message.trimFeedbackEdges(),
        title = title?.trimFeedbackEdges()?.takeIf { it.isNotEmpty() },
        email = email?.trimFeedbackEdges()?.takeIf { it.isNotEmpty() },
        diagnostics = diagnostics.clamped(),
        dictated = if (dictated == true || voiceNote?.dictated == true) true else null,
        screenshotBytes = screenshotBytes?.takeIf { it.isNotEmpty() },
    )

    /** A copy without the contact address. Call this when the target repo is public. */
    fun withoutEmail(): FeedbackReport = copy(email = null)

    /** Apply the repo policy. A public repo strips email, dictated flag, screenshot, voice note, and video. */
    fun forRepo(isPublicRepo: Boolean): FeedbackReport =
        if (isPublicRepo) {
            copy(email = null, dictated = null, screenshotBytes = null, voiceNote = null, videoClip = null)
        } else {
            this
        }

    /** True when at least one media file goes straight to storage. */
    fun hasMedia(): Boolean = screenshotBytes != null || voiceNote != null || videoClip != null

    /** Return the first problem, or null when the report is valid. */
    @Suppress("ReturnCount")
    fun validationProblem(isPublicRepo: Boolean = false): FeedbackProblem? {
        val clean = forRepo(isPublicRepo).normalized()
        if (!APP_ID_PATTERN.matches(clean.appId)) return FeedbackProblem.BAD_APP_ID
        val screenshot = clean.screenshotBytes
        if (screenshot != null && screenshot.size > FeedbackLimits.MAX_SCREENSHOT_BYTES) {
            return FeedbackProblem.SCREENSHOT_TOO_LARGE
        }
        val voice = clean.voiceNote
        if (voice != null) {
            if (voice.m4aBytes.isEmpty() || voice.durationMs <= 0) return FeedbackProblem.AUDIO_INVALID
            if (voice.m4aBytes.size > FeedbackLimits.MAX_AUDIO_BYTES) return FeedbackProblem.AUDIO_TOO_LARGE
            if (voice.durationMs > FeedbackLimits.MAX_AUDIO_DURATION_MS) return FeedbackProblem.AUDIO_TOO_LONG
        }
        val video = clean.videoClip
        if (video != null) {
            if (video.sizeBytes <= 0 || video.durationMs <= 0) return FeedbackProblem.VIDEO_INVALID
            if (video.sizeBytes > FeedbackLimits.MAX_VIDEO_BYTES) return FeedbackProblem.VIDEO_TOO_LARGE
            if (video.durationMs > FeedbackLimits.MAX_VIDEO_DURATION_MS) return FeedbackProblem.VIDEO_INVALID
        }
        val messageLength = FeedbackLimits.codePointCount(clean.message)
        if (messageLength == 0 && clean.voiceNote == null && clean.videoClip == null) {
            return FeedbackProblem.EMPTY_MESSAGE
        }
        if (messageLength > FeedbackLimits.MAX_MESSAGE) return FeedbackProblem.MESSAGE_TOO_LONG
        val title = clean.title
        if (title != null && FeedbackLimits.codePointCount(title) > FeedbackLimits.MAX_TITLE) {
            return FeedbackProblem.TITLE_TOO_LONG
        }
        val email = clean.email
        if (email != null &&
            (FeedbackLimits.codePointCount(email) > FeedbackLimits.MAX_EMAIL ||
                !EMAIL_PATTERN.matches(email))
        ) {
            return FeedbackProblem.INVALID_EMAIL
        }
        if (clean.bodySizeBytes() > FeedbackLimits.MAX_BODY_BYTES) {
            return FeedbackProblem.BODY_TOO_LARGE
        }
        return null
    }

    /**
     * Encoded JSON size in UTF-8 bytes. The 16384-byte rule covers the JSON body only:
     * the report plus its media IDs. Media bytes never count against it (decision 19).
     * Each present kind adds a full-length placeholder ID, so the check is an upper bound.
     */
    fun bodySizeBytes(): Int =
        FeedbackJson.encodeReport(normalized(), mediaIdPlaceholders()).toByteArray(Charsets.UTF_8).size

    /** The media kinds this report uploads, in wire order. */
    fun mediaKinds(): List<MediaKind> = buildList {
        if (screenshotBytes != null) add(MediaKind.SCREENSHOT)
        if (voiceNote != null) add(MediaKind.AUDIO)
        if (videoClip != null) add(MediaKind.VIDEO)
    }

    private fun mediaIdPlaceholders(): Map<MediaKind, String>? =
        if (!hasMedia()) null else mediaKinds().associateWith { MEDIA_ID_PLACEHOLDER }

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is FeedbackReport) return false
        return appId == other.appId &&
            reportId == other.reportId &&
            installId == other.installId &&
            type == other.type &&
            message == other.message &&
            title == other.title &&
            email == other.email &&
            diagnostics == other.diagnostics &&
            dictated == other.dictated &&
            screenshotBytes.contentEqualsNullable(other.screenshotBytes) &&
            voiceNote == other.voiceNote &&
            videoClip == other.videoClip
    }

    override fun hashCode(): Int {
        var result = appId.hashCode()
        result = 31 * result + reportId.hashCode()
        result = 31 * result + installId.hashCode()
        result = 31 * result + type.hashCode()
        result = 31 * result + message.hashCode()
        result = 31 * result + (title?.hashCode() ?: 0)
        result = 31 * result + (email?.hashCode() ?: 0)
        result = 31 * result + diagnostics.hashCode()
        result = 31 * result + (dictated?.hashCode() ?: 0)
        result = 31 * result + (screenshotBytes?.contentHashCode() ?: 0)
        result = 31 * result + (voiceNote?.hashCode() ?: 0)
        result = 31 * result + (videoClip?.hashCode() ?: 0)
        return result
    }

    fun toJson(): String = FeedbackJson.encodeReport(normalized())

    /** Waiting-draft summary label: title if non-blank, else first 40 code points of message. */
    fun draftLabel(): String = draftLabelFor(title = title, message = message)

    /** Preview rows and the exact text. The preview never shows `installId` or `reportId`. */
    fun preview(isPublicRepo: Boolean): FeedbackDuckPreview = FeedbackDuckPreview(
        rows = previewRows(isPublicRepo),
        exactJson = FeedbackJson.previewText(forRepo(isPublicRepo).normalized()),
    )

    private fun previewRows(isPublicRepo: Boolean): List<FeedbackDuckPreviewRow> {
        val visible = forRepo(isPublicRepo).normalized()
        val rows = mutableListOf(
            FeedbackDuckPreviewRow(FeedbackDuckPreviewField.TYPE, visible.type.wire),
        )
        visible.title?.let { rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.TITLE, it) }
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.MESSAGE, visible.message)
        visible.email?.let { rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.EMAIL, it) }
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.PLATFORM, visible.diagnostics.platform)
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.OS_VERSION, visible.diagnostics.osVersion)
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.APP_VERSION, visible.diagnostics.appVersion)
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.BUILD, visible.diagnostics.build)
        rows += FeedbackDuckPreviewRow(FeedbackDuckPreviewField.LOCALE, visible.diagnostics.locale)
        return rows
    }

    companion object {
        /** A full-length media ID. The 16384-byte check uses it as an upper bound. */
        private const val MEDIA_ID_PLACEHOLDER = "00000000000000000000000000000000"

        /** True when the email matches the contract pattern and length limit. */
        fun isEmailValid(email: String): Boolean =
            FeedbackLimits.codePointCount(email) <= FeedbackLimits.MAX_EMAIL && EMAIL_PATTERN.matches(email)

        fun draftLabelFor(title: String?, message: String): String {
            val cleanTitle = title?.trimFeedbackEdges()?.takeIf { it.isNotEmpty() }
            if (cleanTitle != null) return cleanTitle
            val cleanMessage = message.trimFeedbackEdges()
            return FeedbackLimits.clamp(cleanMessage, FeedbackLimits.MAX_DRAFT_LABEL)
        }
    }
}

/** A local problem. The UI maps each value to one string resource. */
internal enum class FeedbackProblem {
    BAD_APP_ID,
    EMPTY_MESSAGE,
    MESSAGE_TOO_LONG,
    TITLE_TOO_LONG,
    INVALID_EMAIL,
    BODY_TOO_LARGE,
    SCREENSHOT_TOO_LARGE,
    AUDIO_TOO_LARGE,
    AUDIO_TOO_LONG,
    AUDIO_INVALID,
    VIDEO_TOO_LARGE,
    VIDEO_INVALID,
}

private fun ByteArray?.contentEqualsNullable(other: ByteArray?): Boolean = when {
    this == null && other == null -> true
    this != null && other != null -> this.contentEquals(other)
    else -> false
}

/** One field in the preview list. The app supplies the localized label for each value. */
internal enum class FeedbackDuckPreviewField {
    TYPE,
    TITLE,
    MESSAGE,
    EMAIL,
    PLATFORM,
    OS_VERSION,
    APP_VERSION,
    BUILD,
    LOCALE,
}

internal data class FeedbackDuckPreviewRow(
    val field: FeedbackDuckPreviewField,
    val value: String,
)

/** Data for the preview screen. `exactJson` is the exact text the user sees before Send. */
internal data class FeedbackDuckPreview(
    val rows: List<FeedbackDuckPreviewRow>,
    val exactJson: String,
)

/** The result of one send attempt. */
internal sealed interface FeedbackDuckResult {
    /** True only when a later attempt can succeed without edits. */
    val isRetryable: Boolean

    /** 2xx. Delete the draft. */
    data class Delivered(val reportId: String, val issueUrl: String?) : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    /** 400. Keep the draft. Ask the user to fix the named field. */
    data class Rejected(val status: Int, val field: String?) : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    /** 403. The app is unknown or disabled. Keep the draft. */
    data object Disabled : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    /** `/v2/uploads` 503 `uploads_not_configured`. This Worker cannot take media. Keep the draft. */
    data object MediaUnavailable : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    /** 413 or a local body over 16384 bytes. Keep the draft. */
    data object TooLarge : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    /** 429, 5xx, or a network error. Keep the draft. Retry later. */
    data class Retry(val afterSeconds: Long?) : FeedbackDuckResult {
        override val isRetryable: Boolean get() = true
    }

    /** Any other 4xx or status. Keep the draft. The user can discard it. */
    data class Unexpected(val status: Int) : FeedbackDuckResult {
        override val isRetryable: Boolean get() = false
    }

    companion object {
        /** Parse Retry-After as whole seconds (HTTP delay-seconds). Negative or non-integer values return null. */
        fun parseRetryAfterHeader(header: String?): Long? =
            header?.trim()?.toLongOrNull()?.takeIf { it >= 0L }

        /** Map one HTTP response to a result. This function is pure, so unit tests stay simple. */
        @Suppress("ReturnCount")
        fun fromStatus(
            status: Int,
            body: String,
            retryAfterSeconds: Long?,
            fallbackReportId: String,
        ): FeedbackDuckResult = when {
            status in 200..299 -> Delivered(
                reportId = fallbackReportId,
                issueUrl = FeedbackJson.textField(body, "issueUrl"),
            )
            status == 400 -> Rejected(400, FeedbackJson.errorField(body))
            status == 403 -> Disabled
            status == 413 -> TooLarge
            status == 429 -> Retry(retryAfterSeconds?.takeIf { it >= 0L } ?: DEFAULT_RETRY_SECONDS)
            status == 0 -> Retry(null)
            status in 500..599 -> Retry(null)
            else -> Unexpected(status)
        }

        private const val DEFAULT_RETRY_SECONDS = 60L
    }
}

private val APP_ID_PATTERN = Regex("^[a-z0-9-]{1,64}$")
private val EMAIL_PATTERN = Regex("^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$")

/** A tiny JSON tree. It keeps the SDK free of third-party JSON dependencies. */
internal sealed interface JsonValue {
    data class TextValue(val value: String) : JsonValue
    data class IntValue(val value: Long) : JsonValue
    data class DoubleValue(val value: Double) : JsonValue
    data class BoolValue(val value: Boolean) : JsonValue
    data class ArrayValue(val values: List<JsonValue>) : JsonValue
    data class ObjectValue(val values: Map<String, JsonValue>) : JsonValue
    data object NullValue : JsonValue
}

/** JSON encoding and decoding for the wire body and the local draft. */
internal object FeedbackJson {
    fun encodeReport(report: FeedbackReport, media: Map<MediaKind, String>? = null): String =
        stringify(reportValue(report, media))

    /** The exact preview text. It keeps sorted keys and drops identifiers. */
    fun previewText(report: FeedbackReport): String {
        val fields = reportValue(report).values
            .filterKeys { it != "installId" && it != "reportId" }
            .toSortedMap()
        return prettyStringify(JsonValue.ObjectValue(fields))
    }

    /** The wire object for one report. The local draft reuses it (with no media IDs). */
    fun reportValue(report: FeedbackReport, media: Map<MediaKind, String>? = null): JsonValue.ObjectValue {
        val fields = linkedMapOf<String, JsonValue>(
            "v" to JsonValue.IntValue(FeedbackLimits.VERSION.toLong()),
            "appId" to JsonValue.TextValue(report.appId),
            "reportId" to JsonValue.TextValue(report.reportId),
            "installId" to JsonValue.TextValue(report.installId),
            "type" to JsonValue.TextValue(report.type.wire),
            "message" to JsonValue.TextValue(report.message),
            "diagnostics" to JsonValue.ObjectValue(
                linkedMapOf(
                    "platform" to JsonValue.TextValue(report.diagnostics.platform),
                    "osVersion" to JsonValue.TextValue(report.diagnostics.osVersion),
                    "appVersion" to JsonValue.TextValue(report.diagnostics.appVersion),
                    "build" to JsonValue.TextValue(report.diagnostics.build),
                    "locale" to JsonValue.TextValue(report.diagnostics.locale),
                ),
            ),
        )
        report.title?.let { fields["title"] = JsonValue.TextValue(it) }
        report.email?.let { fields["email"] = JsonValue.TextValue(it) }
        if (report.dictated == true) {
            fields["dictated"] = JsonValue.BoolValue(true)
        }
        if (!media.isNullOrEmpty()) {
            val ids = linkedMapOf<String, JsonValue>()
            for (kind in MediaKind.entries) {
                media[kind]?.let { ids[kind.wire] = JsonValue.TextValue(it) }
            }
            if (ids.isNotEmpty()) {
                fields["media"] = JsonValue.ObjectValue(ids)
            }
        }
        return JsonValue.ObjectValue(fields)
    }

    fun stringify(value: JsonValue): String = when (value) {
        is JsonValue.TextValue -> quote(value.value)
        is JsonValue.IntValue -> value.value.toString()
        is JsonValue.DoubleValue -> value.value.toString()
        is JsonValue.BoolValue -> value.value.toString()
        is JsonValue.NullValue -> "null"
        is JsonValue.ArrayValue -> value.values.joinToString(prefix = "[", postfix = "]") { stringify(it) }
        is JsonValue.ObjectValue -> value.values.entries.joinToString(prefix = "{", postfix = "}") {
            "${quote(it.key)}:${stringify(it.value)}"
        }
    }

    /** Two space indentation, the same shape as the iOS preview. */
    fun prettyStringify(value: JsonValue, indent: String = ""): String = when (value) {
        is JsonValue.ObjectValue -> {
            if (value.values.isEmpty()) {
                "{}"
            } else {
                val inner = indent + "  "
                val body = value.values.entries.sortedBy { it.key }.joinToString(",\n") {
                    "$inner${quote(it.key)}: ${prettyStringify(it.value, inner)}"
                }
                "{\n$body\n$indent}"
            }
        }
        is JsonValue.ArrayValue -> {
            if (value.values.isEmpty()) {
                "[]"
            } else {
                val inner = indent + "  "
                val body = value.values.joinToString(",\n") { inner + prettyStringify(it, inner) }
                "[\n$body\n$indent]"
            }
        }
        else -> stringify(value)
    }

    fun quote(text: String): String = buildString {
        append('"')
        text.forEach { char ->
            when (char) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                '\b' -> append("\\b")
                '\u000C' -> append("\\f")
                '\u2028' -> append("\\u2028")
                '\u2029' -> append("\\u2029")
                else -> if (char < ' ') append("\\u").append(char.code.toString(16).padStart(4, '0')) else append(char)
            }
        }
        append('"')
    }

    fun parseObject(text: String): JsonValue.ObjectValue? = JsonReader(text).read() as? JsonValue.ObjectValue

    fun textField(json: String, key: String): String? =
        objectField(parseObject(json), key)?.let { it as? JsonValue.TextValue }?.value

    /** The field after `invalid:`. Any other error text yields null. */
    fun errorField(body: String): String? {
        val error = textField(body, "error") ?: return null
        if (!error.startsWith("invalid:")) return null
        return error.removePrefix("invalid:").takeIf { it.isNotEmpty() }
    }

    /** The media kind after `missing:`. Any other error text yields null. */
    fun missingField(body: String): String? {
        val error = textField(body, "error") ?: return null
        if (!error.startsWith("missing:")) return null
        return error.removePrefix("missing:").takeIf { it.isNotEmpty() }
    }

    fun objectField(value: JsonValue?, key: String): JsonValue? =
        (value as? JsonValue.ObjectValue)?.values?.get(key)

    fun textField(value: JsonValue?, key: String): String? =
        (objectField(value, key) as? JsonValue.TextValue)?.value

    fun intField(value: JsonValue?, key: String): Long? =
        (objectField(value, key) as? JsonValue.IntValue)?.value

    fun boolField(value: JsonValue?, key: String): Boolean? =
        (objectField(value, key) as? JsonValue.BoolValue)?.value
}

/** A strict reader for the small JSON documents this SDK writes and reads. */
@Suppress("TooManyFunctions")
internal class JsonReader(private val text: String) {
    private var index = 0

    fun read(): JsonValue? = try {
        val value = readValue()
        skipWhitespace()
        if (index == text.length) value else null
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun readValue(): JsonValue {
        skipWhitespace()
        return when (peek()) {
            '{' -> readObject()
            '[' -> readArray()
            '"' -> JsonValue.TextValue(readString())
            't' -> readLiteral("true", JsonValue.BoolValue(true))
            'f' -> readLiteral("false", JsonValue.BoolValue(false))
            'n' -> readLiteral("null", JsonValue.NullValue)
            else -> readNumber()
        }
    }

    private fun readObject(): JsonValue.ObjectValue {
        expect('{')
        val values = linkedMapOf<String, JsonValue>()
        skipWhitespace()
        if (peek() == '}') {
            index += 1
            return JsonValue.ObjectValue(values)
        }
        while (true) {
            skipWhitespace()
            val key = readString()
            skipWhitespace()
            expect(':')
            values[key] = readValue()
            skipWhitespace()
            when (next()) {
                ',' -> Unit
                '}' -> return JsonValue.ObjectValue(values)
                else -> fail("Bad object separator")
            }
        }
    }

    private fun readArray(): JsonValue.ArrayValue {
        expect('[')
        val values = mutableListOf<JsonValue>()
        skipWhitespace()
        if (peek() == ']') {
            index += 1
            return JsonValue.ArrayValue(values)
        }
        while (true) {
            values += readValue()
            skipWhitespace()
            when (next()) {
                ',' -> Unit
                ']' -> return JsonValue.ArrayValue(values)
                else -> fail("Bad array separator")
            }
        }
    }

    private fun readString(): String {
        expect('"')
        val builder = StringBuilder()
        while (true) {
            if (index >= text.length) fail("Unterminated string")
            when (val char = text[index++]) {
                '"' -> return builder.toString()
                '\\' -> builder.append(readEscape())
                else -> builder.append(char)
            }
        }
    }

    private fun readEscape(): Char {
        if (index >= text.length) fail("Bad escape")
        return when (val escape = text[index++]) {
            '"' -> '"'
            '\\' -> '\\'
            '/' -> '/'
            'b' -> '\b'
            'f' -> '\u000C'
            'n' -> '\n'
            'r' -> '\r'
            't' -> '\t'
            'u' -> readUnicodeEscape()
            else -> fail("Bad escape $escape")
        }
    }

    private fun readUnicodeEscape(): Char {
        if (index + 4 > text.length) fail("Short unicode escape")
        val hex = text.substring(index, index + 4)
        index += 4
        return hex.toIntOrNull(16)?.toChar() ?: fail("Bad unicode escape")
    }

    private fun readNumber(): JsonValue {
        val start = index
        while (index < text.length && text[index] in "-+.eE0123456789") index += 1
        if (start == index) fail("Bad value")
        val raw = text.substring(start, index)
        raw.toLongOrNull()?.let { return JsonValue.IntValue(it) }
        raw.toDoubleOrNull()?.let { return JsonValue.DoubleValue(it) }
        return fail("Bad number")
    }

    private fun readLiteral(literal: String, value: JsonValue): JsonValue {
        if (!text.startsWith(literal, index)) fail("Bad literal")
        index += literal.length
        return value
    }

    private fun skipWhitespace() {
        while (index < text.length && text[index].isWhitespace()) index += 1
    }

    private fun peek(): Char = if (index < text.length) text[index] else fail("Unexpected end")

    private fun next(): Char = if (index < text.length) text[index++] else fail("Unexpected end")

    private fun expect(expected: Char) {
        if (next() != expected) fail("Expected $expected")
    }

    private fun fail(message: String): Nothing = throw IllegalArgumentException(message)
}
