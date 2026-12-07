package com.eslamx.feedbackduck

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** One outbound multipart HTTP request. */
internal class FeedbackHttpRequest(
    val url: String,
    val contentType: String,
    val body: ByteArray,
    val timeoutMillis: Int,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (
            other is FeedbackHttpRequest &&
                url == other.url &&
                contentType == other.contentType &&
                body.contentEquals(other.body) &&
                timeoutMillis == other.timeoutMillis
            )

    override fun hashCode(): Int {
        var result = url.hashCode()
        result = 31 * result + contentType.hashCode()
        result = 31 * result + body.contentHashCode()
        result = 31 * result + timeoutMillis
        return result
    }
}

/** One HTTP response. Status 0 means the request never reached the server. */
internal data class FeedbackHttpResponse(
    val status: Int,
    val body: String = "",
    val retryAfterSeconds: Long? = null,
)

/** A small seam for unit tests. A fake transport avoids a real network call. */
internal fun interface FeedbackTransport {
    suspend fun post(request: FeedbackHttpRequest): FeedbackHttpResponse
}

/** Sends one report to the relay as `multipart/form-data`. */
internal class FeedbackDuckClient(
    private val transport: FeedbackTransport,
    private val isPublicRepo: Boolean = false,
    private val endpoint: String,
) {
    fun multipartBody(report: FeedbackReport, boundary: String): ByteArray {
        val out = ByteArrayOutputStream()
        appendPart(
            out = out,
            boundary = boundary,
            name = "report",
            filename = null,
            contentType = "application/json",
            bytes = report.toJson().toByteArray(Charsets.UTF_8),
        )
        report.screenshotBytes?.let { screenshotBytes ->
            appendPart(
                out = out,
                boundary = boundary,
                name = "screenshot",
                filename = "screenshot.jpg",
                contentType = "image/jpeg",
                bytes = screenshotBytes,
            )
        }
        report.voiceNote?.let { voiceNote ->
            appendPart(
                out = out,
                boundary = boundary,
                name = "audio",
                filename = "voice.m4a",
                contentType = "audio/mp4",
                bytes = voiceNote.m4aBytes,
            )
        }
        out.write("--$boundary--\r\n".toByteArray(Charsets.UTF_8))
        return out.toByteArray()
    }

    @Suppress("LongParameterList")
    private fun appendPart(
        out: ByteArrayOutputStream,
        boundary: String,
        name: String,
        filename: String?,
        contentType: String,
        bytes: ByteArray,
    ) {
        val header = buildString {
            append("--").append(boundary).append("\r\n")
            append("Content-Disposition: form-data; name=\"").append(name).append('"')
            if (filename != null) {
                append("; filename=\"").append(filename).append('"')
            }
            append("\r\n")
            append("Content-Type: ").append(contentType).append("\r\n\r\n")
        }
        out.write(header.toByteArray(Charsets.UTF_8))
        out.write(bytes)
        out.write("\r\n".toByteArray(Charsets.UTF_8))
    }

    @Suppress("ReturnCount")
    suspend fun send(report: FeedbackReport): FeedbackDuckResult {
        val payload = report.forRepo(isPublicRepo).normalized()
        when (payload.validationProblem(isPublicRepo)) {
            FeedbackProblem.BODY_TOO_LARGE,
            FeedbackProblem.SCREENSHOT_TOO_LARGE,
            FeedbackProblem.AUDIO_TOO_LARGE,
            -> return FeedbackDuckResult.TooLarge
            FeedbackProblem.AUDIO_TOO_LONG,
            FeedbackProblem.AUDIO_INVALID,
            -> return FeedbackDuckResult.Rejected(400, "audio")
            else -> Unit
        }
        val boundary = "FeedbackDuck-${UUID.randomUUID()}"
        val body = multipartBody(payload, boundary)
        val hasMedia = payload.screenshotBytes != null || payload.voiceNote != null
        val timeoutMillis = if (hasMedia) {
            UrlConnectionTransport.MEDIA_TIMEOUT_MILLIS
        } else {
            UrlConnectionTransport.DEFAULT_TIMEOUT_MILLIS
        }
        val request = FeedbackHttpRequest(
            url = feedbackUrl(endpoint),
            contentType = "multipart/form-data; boundary=$boundary",
            body = body,
            timeoutMillis = timeoutMillis,
        )
        val response = try {
            transport.post(request)
        } catch (_: IOException) {
            return FeedbackDuckResult.Retry(afterSeconds = null)
        } catch (_: SecurityException) {
            return FeedbackDuckResult.Retry(afterSeconds = null)
        } catch (_: IllegalArgumentException) {
            return FeedbackDuckResult.Retry(afterSeconds = null)
        }
        return FeedbackDuckResult.fromStatus(
            status = response.status,
            body = response.body,
            retryAfterSeconds = response.retryAfterSeconds,
            fallbackReportId = payload.reportId,
        )
    }

    companion object {
        fun feedbackUrl(endpoint: String): String {
            val trimmed = endpoint.trimEnd('/')
            return if (trimmed.endsWith("/v2/feedback")) trimmed else "$trimmed/v2/feedback"
        }
    }
}

/** The production transport. It runs on Dispatchers.IO and uses 8s (or 30s with media) timeout. */
internal class UrlConnectionTransport(
    private val connectTimeoutMillis: Int? = null,
    private val readTimeoutMillis: Int? = null,
) : FeedbackTransport {
    override suspend fun post(request: FeedbackHttpRequest): FeedbackHttpResponse =
        withContext(Dispatchers.IO) {
            val connection = openConnection(
                request = request,
                connectTimeoutMs = connectTimeoutMillis ?: request.timeoutMillis,
                readTimeoutMs = readTimeoutMillis ?: request.timeoutMillis,
            )
            try {
                connection.outputStream.use { stream ->
                    stream.write(request.body)
                }
                val status = connection.responseCode
                val stream = if (status in 200..299) connection.inputStream else connection.errorStream
                val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
                FeedbackHttpResponse(
                    status = status,
                    body = text,
                    retryAfterSeconds = FeedbackDuckResult.parseRetryAfterHeader(
                        connection.getHeaderField("Retry-After"),
                    ),
                )
            } finally {
                connection.disconnect()
            }
        }

    private fun openConnection(
        request: FeedbackHttpRequest,
        connectTimeoutMs: Int,
        readTimeoutMs: Int,
    ): HttpURLConnection =
        (URI.create(request.url).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            setRequestProperty("Content-Type", request.contentType)
            setRequestProperty("Accept", "application/json")
            setRequestProperty("User-Agent", USER_AGENT)
        }

    companion object {
        const val DEFAULT_TIMEOUT_MILLIS = 8_000
        const val MEDIA_TIMEOUT_MILLIS = 30_000
        private const val USER_AGENT = "FeedbackDuck/2 (android)"
    }
}
