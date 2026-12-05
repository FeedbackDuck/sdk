package com.eslamx.feedbackduck

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** One HTTP response. Status 0 means the request never reached the server. */
internal data class FeedbackHttpResponse(
    val status: Int,
    val body: String = "",
    val retryAfterSeconds: Long? = null,
)

/** A small seam for unit tests. A fake transport avoids a real network call. */
internal fun interface FeedbackTransport {
    suspend fun post(url: String, body: String): FeedbackHttpResponse

    suspend fun post(url: String, body: String, timeoutMillis: Int): FeedbackHttpResponse =
        post(url, body)
}

/** Sends one report to the relay. */
internal class FeedbackDuckClient(
    private val transport: FeedbackTransport,
    private val isPublicRepo: Boolean = false,
    private val endpoint: String,
) {
    suspend fun send(report: FeedbackReport): FeedbackDuckResult {
        val payload = report.forRepo(isPublicRepo).normalized()
        val problem = payload.validationProblem(isPublicRepo)
        if (problem == FeedbackProblem.BODY_TOO_LARGE || problem == FeedbackProblem.SCREENSHOT_TOO_LARGE) {
            return FeedbackDuckResult.TooLarge
        }
        val timeoutMillis = if (payload.screenshot != null) {
            UrlConnectionTransport.SCREENSHOT_TIMEOUT_MILLIS
        } else {
            UrlConnectionTransport.DEFAULT_TIMEOUT_MILLIS
        }
        val response = try {
            transport.post(endpoint, payload.toJson(), timeoutMillis)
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
}

/** The production transport. It runs on Dispatchers.IO and uses 8s (or 30s with screenshot) timeout. */
internal class UrlConnectionTransport(
    private val connectTimeoutMillis: Int? = null,
    private val readTimeoutMillis: Int? = null,
) : FeedbackTransport {
    override suspend fun post(url: String, body: String): FeedbackHttpResponse =
        post(url, body, DEFAULT_TIMEOUT_MILLIS)

    override suspend fun post(url: String, body: String, timeoutMillis: Int): FeedbackHttpResponse =
        withContext(Dispatchers.IO) {
            val connection = openConnection(
                url = url,
                connectTimeoutMs = connectTimeoutMillis ?: timeoutMillis,
                readTimeoutMs = readTimeoutMillis ?: timeoutMillis,
            )
            try {
                connection.outputStream.use { stream ->
                    stream.write(body.toByteArray(Charsets.UTF_8))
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
        url: String,
        connectTimeoutMs: Int,
        readTimeoutMs: Int,
    ): HttpURLConnection =
        (URI.create(url).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            setRequestProperty("Content-Type", "application/json; charset=utf-8")
            setRequestProperty("Accept", "application/json")
            setRequestProperty("User-Agent", USER_AGENT)
        }

    companion object {
        const val DEFAULT_TIMEOUT_MILLIS = 8_000
        const val SCREENSHOT_TIMEOUT_MILLIS = 30_000
        private const val USER_AGENT = "FeedbackDuck/1 (android)"
    }
}
