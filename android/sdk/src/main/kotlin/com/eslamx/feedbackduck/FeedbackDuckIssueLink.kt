package com.eslamx.feedbackduck

import androidx.core.net.toUri

/** Input for the "Post with my GitHub account" link. It matches the Worker title rule. */
internal data class FeedbackDuckIssueContext(
    val slug: String,
    val typeLabel: String,
    val title: String?,
    val message: String,
    val fieldLabel: String,
    val valueLabel: String,
    val osLabel: String,
    val osValue: String,
    val appVersionLabel: String,
    val appVersionValue: String,
    val languageLabel: String,
    val languageValue: String,
)

/** Pure builder for the prefilled GitHub issue URL. */
internal object FeedbackDuckIssueLink {
    const val DEFAULT_MAX_URL_BYTES = 8000
    const val MAX_TITLE_LINE_LENGTH = 80
    private val SLUG_PATTERN = Regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")

    /** The Worker title rule: the user title, else "<type label>: <first line, max 80 chars>". */
    fun title(context: FeedbackDuckIssueContext): String {
        val cleanTitle = context.title?.trimFeedbackEdges()
        if (!cleanTitle.isNullOrEmpty()) return cleanTitle
        val firstLine = context.message.lineSequence().firstOrNull().orEmpty().trimFeedbackEdges()
        return "${context.typeLabel}: ${FeedbackLimits.clamp(firstLine, MAX_TITLE_LINE_LENGTH)}"
    }

    /** The prefilled body: the message, then a diagnostics table. */
    fun body(context: FeedbackDuckIssueContext, messagePrefix: String): String {
        val message = messagePrefix.trimFeedbackEdges()
        val table = listOf(
            "| ${escapeCell(context.fieldLabel)} | ${escapeCell(context.valueLabel)} |",
            "| --- | --- |",
            "| ${escapeCell(context.osLabel)} | ${escapeCell(context.osValue)} |",
            "| ${escapeCell(context.appVersionLabel)} | ${escapeCell(context.appVersionValue)} |",
            "| ${escapeCell(context.languageLabel)} | ${escapeCell(context.languageValue)} |",
        ).joinToString("\n")
        return if (message.isEmpty()) table else "$message\n\n$table"
    }

    /** Builds the URL and trims the body so the full URL stays under [maxUrlBytes]. */
    fun url(
        context: FeedbackDuckIssueContext,
        maxUrlBytes: Int = DEFAULT_MAX_URL_BYTES,
    ): String? {
        if (!isValidSlug(context.slug)) return null
        val title = title(context)
        val message = context.message.trimFeedbackEdges()
        val basePrefix = "https://github.com/${context.slug}/issues/new?title="

        fun build(titleText: String, messagePrefix: String): String {
            val encodedTitle = percentEncode(titleText)
            val encodedBody = percentEncode(body(context, messagePrefix))
            return "$basePrefix$encodedTitle&body=$encodedBody"
        }

        fun fits(titleText: String, messagePrefix: String): Boolean =
            build(titleText, messagePrefix).toByteArray(Charsets.UTF_8).size < maxUrlBytes

        val messageLength = FeedbackLimits.codePointCount(message)
        var low = 0
        var high = messageLength
        var bestMessage = ""
        while (low <= high) {
            val mid = (low + high) / 2
            val candidate = FeedbackLimits.clamp(message, mid)
            if (fits(title, candidate)) {
                bestMessage = candidate
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        if (fits(title, bestMessage)) {
            return build(title, bestMessage)
        }

        var shortTitle = title
        while (shortTitle.isNotEmpty()) {
            shortTitle = FeedbackLimits.clamp(shortTitle, FeedbackLimits.codePointCount(shortTitle) - 1)
            if (fits(shortTitle, "")) {
                return build(shortTitle, "")
            }
        }
        return null
    }

    /** True when the slug is exactly `owner/name` with safe ASCII characters and no dot segments. */
    fun isValidSlug(slug: String): Boolean {
        if (!SLUG_PATTERN.matches(slug)) return false
        val parts = slug.split('/')
        return parts.size == 2 && parts.none { it == "." || it == ".." }
    }

    /** True only for a plain https URL on the exact host `github.com`. */
    fun isTrustedGitHubUrl(url: String?): Boolean {
        if (url == null) return false
        val uri = runCatching { url.toUri() }.getOrNull() ?: return false
        return uri.scheme.equals("https", ignoreCase = true) &&
            uri.host.equals("github.com", ignoreCase = true)
    }

    /** RFC 3986 percent encoding with UTF-8 bytes. A space becomes `%20`. */
    fun percentEncode(text: String): String {
        val hex = "0123456789ABCDEF"
        val builder = StringBuilder()
        for (raw in text.toByteArray(Charsets.UTF_8)) {
            val value = raw.toInt() and 0xFF
            val isUnreserved = (value in 0x41..0x5A) ||
                (value in 0x61..0x7A) ||
                (value in 0x30..0x39) ||
                value == 0x2D ||
                value == 0x2E ||
                value == 0x5F ||
                value == 0x7E
            if (isUnreserved) {
                builder.append(value.toChar())
            } else {
                builder.append('%')
                builder.append(hex[value shr 4])
                builder.append(hex[value and 0x0F])
            }
        }
        return builder.toString()
    }

    private fun escapeCell(value: String): String = value.trimFeedbackEdges()
        .replace("|", "\\|")
        .replace("\n", " ")
        .replace("\r", " ")
}