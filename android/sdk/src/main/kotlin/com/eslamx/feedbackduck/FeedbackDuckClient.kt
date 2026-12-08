package com.eslamx.feedbackduck

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/**
 * One outbound HTTP request: a JSON POST or a presigned media PUT.
 *
 * The body comes from [body] or from [bodyFile]. [bodySizeBytes] is the exact length, so the
 * HTTP stack sets `Content-Length` and never counts it as a signed header.
 */
internal class FeedbackHttpRequest(
    val url: String,
    val method: String,
    val contentType: String?,
    val headers: Map<String, String>,
    val body: ByteArray,
    val bodyFile: File?,
    val bodySizeBytes: Long,
    val timeoutMillis: Int,
    val onProgress: ((Float) -> Unit)? = null,
)

/** One HTTP response. Status 0 means the request never reached the server. */
internal data class FeedbackHttpResponse(
    val status: Int,
    val body: String = "",
    val retryAfterSeconds: Long? = null,
)

/** A small seam for unit tests. A fake transport avoids a real network call. */
internal fun interface FeedbackTransport {
    suspend fun execute(request: FeedbackHttpRequest): FeedbackHttpResponse
}

/**
 * Uploaded media IDs for one report, in memory only (decision 20).
 *
 * The batch keeps the earliest `expiresAt`. The IDs stay valid after the URLs expire, because
 * the R2 objects live 90 days. The 75 minute cap keeps the map small.
 */
internal class UploadIdCache {
    private val lock = Any()
    private val entries = mutableMapOf<String, Entry>()

    /** The stored IDs when the entry is still inside the retention window. */
    fun lookup(reportId: String, nowMillis: Long): Map<MediaKind, String>? = synchronized(lock) {
        val entry = entries[reportId] ?: return null
        if (nowMillis >= entry.earliestExpiresAtMillis + RETAIN_MILLIS) {
            entries.remove(reportId)
            return null
        }
        entry.ids
    }

    fun store(reportId: String, ids: Map<MediaKind, String>, earliestExpiresAtMillis: Long) {
        synchronized(lock) {
            entries[reportId] = Entry(ids, earliestExpiresAtMillis)
        }
    }

    /** Forget one report. A later send of it uploads every file again. */
    fun drop(reportId: String) {
        synchronized(lock) {
            entries.remove(reportId)
        }
    }

    /** Drop the entry at the end of a send that can never reuse it. */
    fun complete(reportId: String, result: FeedbackDuckResult) {
        when (result) {
            is FeedbackDuckResult.Delivered,
            is FeedbackDuckResult.Rejected,
            FeedbackDuckResult.Disabled,
            FeedbackDuckResult.MediaUnavailable,
            -> drop(reportId)
            else -> Unit
        }
    }

    fun clear() {
        synchronized(lock) {
            entries.clear()
        }
    }

    private data class Entry(
        val ids: Map<MediaKind, String>,
        val earliestExpiresAtMillis: Long,
    )

    private companion object {
        /** 75 minutes in milliseconds. */
        const val RETAIN_MILLIS = 75L * 60L * 1000L
    }
}

/**
 * Sends one report. Text goes to `/v2/feedback` as JSON. Media goes straight to R2 with the
 * presigned URLs from `/v2/uploads`, then the report names the uploaded IDs.
 */
internal class FeedbackDuckClient(
    private val transport: FeedbackTransport,
    private val isPublicRepo: Boolean = false,
    private val endpoint: String,
    private val clock: () -> Long = System::currentTimeMillis,
    private val backoff: suspend (Long) -> Unit = { delay(it) },
    private val uploadIds: UploadIdCache = UploadIdCache(),
) {
    /**
     * Send one report. [onVideoProgress] receives the video PUT fraction from 0.0 to 1.0 on any
     * thread, at most about ten times. Other PUTs never call it.
     */
    @Suppress("ReturnCount")
    suspend fun send(
        report: FeedbackReport,
        onVideoProgress: ((Float) -> Unit)? = null,
    ): FeedbackDuckResult {
        val payload = report.forRepo(isPublicRepo).normalized()
        validationResult(payload.validationProblem(isPublicRepo))?.let { return it }

        val parts = mediaParts(payload)
        var ids = emptyMap<MediaKind, String>()
        if (parts.isNotEmpty()) {
            when (val prepared = prepareIds(payload, parts, onVideoProgress)) {
                is Prepared.Failed -> return prepared.result
                is Prepared.Ready -> ids = prepared.ids
            }
        }

        var result = postReport(payload, ids)
        if (result.missingKind != null && parts.isNotEmpty()) {
            // The Worker no longer sees one of the objects. Upload everything again, once.
            uploadIds.drop(payload.reportId)
            when (val again = upload(payload, parts, onVideoProgress)) {
                is Uploaded.Failed -> {
                    uploadIds.complete(payload.reportId, again.result)
                    return again.result
                }
                is Uploaded.Ready -> ids = again.ids
            }
            result = postReport(payload, ids)
            if (result.missingKind != null) {
                uploadIds.drop(payload.reportId)
                return FeedbackDuckResult.Retry(afterSeconds = null)
            }
        }

        uploadIds.complete(payload.reportId, result.result)
        return result.result
    }

    private fun validationResult(problem: FeedbackProblem?): FeedbackDuckResult? = when (problem) {
        FeedbackProblem.BODY_TOO_LARGE,
        FeedbackProblem.SCREENSHOT_TOO_LARGE,
        FeedbackProblem.AUDIO_TOO_LARGE,
        FeedbackProblem.VIDEO_TOO_LARGE,
        -> FeedbackDuckResult.TooLarge
        FeedbackProblem.AUDIO_TOO_LONG,
        FeedbackProblem.AUDIO_INVALID,
        -> FeedbackDuckResult.Rejected(400, "audio")
        FeedbackProblem.VIDEO_INVALID -> FeedbackDuckResult.Rejected(400, "video")
        else -> null
    }

    private fun mediaParts(report: FeedbackReport): List<MediaPart> {
        val parts = mutableListOf<MediaPart>()
        report.screenshotBytes?.let {
            parts += MediaPart(MediaKind.SCREENSHOT, it.size.toLong(), bytes = it)
        }
        report.voiceNote?.let {
            parts += MediaPart(MediaKind.AUDIO, it.m4aBytes.size.toLong(), bytes = it.m4aBytes)
        }
        report.videoClip?.let {
            parts += MediaPart(MediaKind.VIDEO, it.sizeBytes, file = it.file)
        }
        return parts
    }

    private suspend fun prepareIds(
        payload: FeedbackReport,
        parts: List<MediaPart>,
        onVideoProgress: ((Float) -> Unit)?,
    ): Prepared {
        val cached = uploadIds.lookup(payload.reportId, clock())
        if (cached != null && cached.keys.containsAll(parts.map { it.kind })) {
            // Only the kinds this report still carries: a removed file must not reach the wire.
            val kinds = parts.map { it.kind }.toSet()
            return Prepared.Ready(cached.filterKeys { it in kinds })
        }
        return when (val uploaded = upload(payload, parts, onVideoProgress)) {
            is Uploaded.Failed -> {
                uploadIds.complete(payload.reportId, uploaded.result)
                Prepared.Failed(uploaded.result)
            }
            is Uploaded.Ready -> Prepared.Ready(uploaded.ids)
        }
    }

    /** One `/v2/uploads` round and its PUTs. Fresh URLs after a `403` happen once. */
    @Suppress("ReturnCount")
    private suspend fun upload(
        payload: FeedbackReport,
        parts: List<MediaPart>,
        onVideoProgress: ((Float) -> Unit)?,
    ): Uploaded {
        val first = requestTickets(payload, parts)
        if (first is Tickets.Failed) return Uploaded.Failed(first.result)
        var tickets = (first as Tickets.Ready).byKind

        var phase = putAll(parts, tickets, onVideoProgress)
        if (phase is PutPhase.NeedsFreshUrls) {
            val stale = parts.filter { it.kind in phase.kinds }
            val second = requestTickets(payload, stale)
            if (second is Tickets.Failed) return Uploaded.Failed(second.result)
            val fresh = (second as Tickets.Ready).byKind
            tickets = tickets + fresh
            phase = putAll(stale, fresh, onVideoProgress)
        }

        return when (phase) {
            is PutPhase.Failed -> Uploaded.Failed(phase.result)
            PutPhase.Done -> {
                val ids = tickets.mapValues { it.value.id }
                uploadIds.store(
                    reportId = payload.reportId,
                    ids = ids,
                    earliestExpiresAtMillis = tickets.values.minOf { it.expiresAtMillis },
                )
                Uploaded.Ready(ids)
            }
            is PutPhase.NeedsFreshUrls -> Uploaded.Failed(FeedbackDuckResult.Retry(afterSeconds = null))
        }
    }

    @Suppress("ReturnCount")
    private suspend fun requestTickets(payload: FeedbackReport, parts: List<MediaPart>): Tickets {
        val body = uploadsJson(payload, parts).toByteArray(Charsets.UTF_8)
        val request = FeedbackHttpRequest(
            url = uploadsUrl(endpoint),
            method = "POST",
            contentType = JSON_CONTENT_TYPE,
            headers = JSON_HEADERS,
            body = body,
            bodyFile = null,
            bodySizeBytes = body.size.toLong(),
            timeoutMillis = UrlConnectionTransport.DEFAULT_TIMEOUT_MILLIS,
        )
        val response = try {
            transport.execute(request)
        } catch (_: IOException) {
            return Tickets.Failed(FeedbackDuckResult.Retry(afterSeconds = null))
        } catch (_: SecurityException) {
            return Tickets.Failed(FeedbackDuckResult.Retry(afterSeconds = null))
        } catch (_: IllegalArgumentException) {
            return Tickets.Failed(FeedbackDuckResult.Retry(afterSeconds = null))
        }

        if (response.status == 503) {
            val error = FeedbackJson.textField(response.body, "error")
            val result = if (error == UPLOADS_NOT_CONFIGURED) {
                FeedbackDuckResult.MediaUnavailable
            } else {
                FeedbackDuckResult.Retry(afterSeconds = null)
            }
            return Tickets.Failed(result)
        }
        if (response.status != 201) {
            return Tickets.Failed(uploadsResult(response))
        }
        val tickets = parseUploads(response.body, parts.map { it.kind })
            ?: return Tickets.Failed(FeedbackDuckResult.Unexpected(response.status))
        return Tickets.Ready(tickets)
    }

    /** A broken upload answer is `unexpected`. Any other code follows the upload mapping. */
    private fun uploadsResult(response: FeedbackHttpResponse): FeedbackDuckResult = when {
        response.status == 400 -> FeedbackDuckResult.Rejected(400, FeedbackJson.errorField(response.body))
        response.status == 403 -> FeedbackDuckResult.Disabled
        response.status == 429 -> FeedbackDuckResult.Retry(
            response.retryAfterSeconds?.takeIf { it >= 0L } ?: DEFAULT_RETRY_SECONDS,
        )
        response.status == 0 || response.status in 500..599 -> FeedbackDuckResult.Retry(afterSeconds = null)
        else -> FeedbackDuckResult.Unexpected(response.status)
    }

    private fun parseUploads(text: String, kinds: List<MediaKind>): Map<MediaKind, UploadTicket>? {
        val root = FeedbackJson.parseObject(text) ?: return null
        val entries = (FeedbackJson.objectField(root, "uploads") as? JsonValue.ArrayValue)?.values ?: return null
        val byKind = mutableMapOf<MediaKind, UploadTicket>()
        for (entry in entries) {
            val wire = FeedbackJson.textField(entry, "kind") ?: return null
            val kind = MediaKind.entries.firstOrNull { it.wire == wire } ?: return null
            val id = FeedbackJson.textField(entry, "id") ?: return null
            if (!MEDIA_ID_PATTERN.matches(id)) return null
            val url = FeedbackJson.textField(entry, "url") ?: return null
            if (!isHttpsUrl(url)) return null
            val headers = parseHeaders(entry) ?: return null
            val expiresAt = FeedbackJson.textField(entry, "expiresAt") ?: return null
            val expiresAtMillis = parseInstantMillis(expiresAt) ?: return null
            byKind[kind] = UploadTicket(kind, id, url, headers, expiresAtMillis)
        }
        if (!kinds.all { byKind.containsKey(it) }) return null
        // Only the kinds this request asked for. An extra entry changes nothing.
        return kinds.mapNotNull { byKind[it] }.associateBy { it.kind }
    }

    /** The signed headers, minus `content-length`: the HTTP stack sets that one. */
    private fun parseHeaders(entry: JsonValue?): Map<String, String>? {
        val fields = (FeedbackJson.objectField(entry, "headers") as? JsonValue.ObjectValue)?.values ?: return null
        val headers = linkedMapOf<String, String>()
        for ((name, value) in fields) {
            val text = (value as? JsonValue.TextValue)?.value ?: return null
            if (name.equals("content-length", ignoreCase = true)) continue
            headers[name] = text
        }
        return headers
    }

    private suspend fun putAll(
        parts: List<MediaPart>,
        tickets: Map<MediaKind, UploadTicket>,
        onVideoProgress: ((Float) -> Unit)?,
    ): PutPhase {
        val outcomes = coroutineScope {
            parts.map { part ->
                async { part.kind to putPart(part, tickets.getValue(part.kind), onVideoProgress) }
            }.map { it.await() }
        }
        val stale = mutableSetOf<MediaKind>()
        for ((kind, outcome) in outcomes) {
            when (outcome) {
                PutOutcome.Done -> Unit
                PutOutcome.StaleUrl -> stale += kind
                is PutOutcome.Failed -> return PutPhase.Failed(outcome.result)
            }
        }
        return if (stale.isEmpty()) PutPhase.Done else PutPhase.NeedsFreshUrls(stale)
    }

    /** One PUT with at most two retries while the URL has not expired. */
    @Suppress("ReturnCount")
    private suspend fun putPart(
        part: MediaPart,
        ticket: UploadTicket,
        onVideoProgress: ((Float) -> Unit)?,
    ): PutOutcome {
        var retries = 0
        while (true) {
            val response = try {
                transport.execute(putRequest(part, ticket, onVideoProgress))
            } catch (_: IOException) {
                null
            } catch (_: SecurityException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            }
            val status = response?.status ?: 0
            when {
                status == 200 || status == 201 || status == 204 -> return PutOutcome.Done
                // The object already exists from an earlier attempt with the same URL.
                status == 412 -> return PutOutcome.Done
                status == 403 -> return PutOutcome.StaleUrl
                status == 0 || status in 500..599 -> {
                    if (retries >= MAX_PUT_RETRIES) return PutOutcome.Failed(FeedbackDuckResult.Retry(null))
                    if (clock() >= ticket.expiresAtMillis) {
                        return PutOutcome.Failed(FeedbackDuckResult.Retry(null))
                    }
                    backoff(PUT_BACKOFF_MILLIS[retries])
                    retries += 1
                }
                else -> return PutOutcome.Failed(FeedbackDuckResult.Unexpected(status))
            }
        }
    }

    private fun putRequest(
        part: MediaPart,
        ticket: UploadTicket,
        onVideoProgress: ((Float) -> Unit)?,
    ): FeedbackHttpRequest {
        val isVideo = part.kind == MediaKind.VIDEO
        return FeedbackHttpRequest(
            url = ticket.url,
            method = "PUT",
            contentType = null,
            headers = ticket.headers,
            body = part.bytes ?: EMPTY_BODY,
            bodyFile = part.file,
            bodySizeBytes = part.sizeBytes,
            timeoutMillis = if (isVideo) VIDEO_UPLOAD_TIMEOUT_MILLIS else MEDIA_UPLOAD_TIMEOUT_MILLIS,
            onProgress = if (isVideo) onVideoProgress else null,
        )
    }

    private suspend fun postReport(
        payload: FeedbackReport,
        ids: Map<MediaKind, String>,
    ): ReportResponse {
        val body = FeedbackJson.encodeReport(payload, ids.ifEmpty { null }).toByteArray(Charsets.UTF_8)
        val request = FeedbackHttpRequest(
            url = feedbackUrl(endpoint),
            method = "POST",
            contentType = JSON_CONTENT_TYPE,
            headers = JSON_HEADERS,
            body = body,
            bodyFile = null,
            bodySizeBytes = body.size.toLong(),
            timeoutMillis = if (ids.isEmpty()) {
                UrlConnectionTransport.DEFAULT_TIMEOUT_MILLIS
            } else {
                UrlConnectionTransport.MEDIA_TIMEOUT_MILLIS
            },
        )
        val response = try {
            transport.execute(request)
        } catch (_: IOException) {
            return ReportResponse(FeedbackDuckResult.Retry(afterSeconds = null), null)
        } catch (_: SecurityException) {
            return ReportResponse(FeedbackDuckResult.Retry(afterSeconds = null), null)
        } catch (_: IllegalArgumentException) {
            return ReportResponse(FeedbackDuckResult.Retry(afterSeconds = null), null)
        }

        if (response.status == 400) {
            val missing = FeedbackJson.missingField(response.body)
                ?.let { wire -> MediaKind.entries.firstOrNull { it.wire == wire } }
            if (missing != null) return ReportResponse(FeedbackDuckResult.Rejected(400, null), missing)
        }
        return ReportResponse(
            result = FeedbackDuckResult.fromStatus(
                status = response.status,
                body = response.body,
                retryAfterSeconds = response.retryAfterSeconds,
                fallbackReportId = payload.reportId,
            ),
            missingKind = null,
        )
    }

    private fun uploadsJson(report: FeedbackReport, parts: List<MediaPart>): String =
        FeedbackJson.stringify(
            JsonValue.ObjectValue(
                linkedMapOf(
                    "v" to JsonValue.IntValue(FeedbackLimits.VERSION.toLong()),
                    "appId" to JsonValue.TextValue(report.appId),
                    "installId" to JsonValue.TextValue(report.installId),
                    "reportId" to JsonValue.TextValue(report.reportId),
                    "files" to JsonValue.ArrayValue(
                        parts.map { part ->
                            JsonValue.ObjectValue(
                                linkedMapOf(
                                    "kind" to JsonValue.TextValue(part.kind.wire),
                                    "size" to JsonValue.IntValue(part.sizeBytes),
                                    "type" to JsonValue.TextValue(part.kind.contentType),
                                ),
                            )
                        },
                    ),
                ),
            ),
        )

    private class MediaPart(
        val kind: MediaKind,
        val sizeBytes: Long,
        val bytes: ByteArray? = null,
        val file: File? = null,
    )

    private class UploadTicket(
        val kind: MediaKind,
        val id: String,
        val url: String,
        val headers: Map<String, String>,
        val expiresAtMillis: Long,
    )

    private class ReportResponse(
        val result: FeedbackDuckResult,
        val missingKind: MediaKind?,
    )

    private sealed interface Prepared {
        class Ready(val ids: Map<MediaKind, String>) : Prepared
        class Failed(val result: FeedbackDuckResult) : Prepared
    }

    private sealed interface Uploaded {
        class Ready(val ids: Map<MediaKind, String>) : Uploaded
        class Failed(val result: FeedbackDuckResult) : Uploaded
    }

    private sealed interface Tickets {
        class Ready(val byKind: Map<MediaKind, UploadTicket>) : Tickets
        class Failed(val result: FeedbackDuckResult) : Tickets
    }

    private sealed interface PutPhase {
        data object Done : PutPhase
        data class Failed(val result: FeedbackDuckResult) : PutPhase
        data class NeedsFreshUrls(val kinds: Set<MediaKind>) : PutPhase
    }

    private sealed interface PutOutcome {
        data object Done : PutOutcome
        data object StaleUrl : PutOutcome
        data class Failed(val result: FeedbackDuckResult) : PutOutcome
    }

    companion object {
        const val MEDIA_UPLOAD_TIMEOUT_MILLIS = 30_000
        const val VIDEO_UPLOAD_TIMEOUT_MILLIS = 120_000
        private const val MAX_PUT_RETRIES = 2
        private val PUT_BACKOFF_MILLIS = longArrayOf(1_000L, 3_000L)
        private const val DEFAULT_RETRY_SECONDS = 60L
        private const val JSON_CONTENT_TYPE = "application/json"
        private const val UPLOADS_NOT_CONFIGURED = "uploads_not_configured"
        private val JSON_HEADERS = mapOf("Accept" to JSON_CONTENT_TYPE)
        private val EMPTY_BODY = ByteArray(0)
        private val MEDIA_ID_PATTERN = Regex("^[0-9a-f]{32}$")

        fun feedbackUrl(endpoint: String): String {
            val trimmed = endpoint.trimEnd('/')
            return if (trimmed.endsWith("/v2/feedback")) trimmed else "$trimmed/v2/feedback"
        }

        fun uploadsUrl(endpoint: String): String {
            val trimmed = endpoint.trimEnd('/')
            return when {
                trimmed.endsWith("/v2/uploads") -> trimmed
                trimmed.endsWith("/v2/feedback") -> trimmed.dropLast("/v2/feedback".length) + "/v2/uploads"
                else -> "$trimmed/v2/uploads"
            }
        }

        private fun isHttpsUrl(url: String): Boolean =
            runCatching { URI.create(url).scheme }.getOrNull()?.equals("https", ignoreCase = true) == true

        private fun parseInstantMillis(text: String): Long? =
            runCatching { Instant.parse(text).toEpochMilli() }.getOrNull()
    }
}

/** The production transport. It runs on `Dispatchers.IO` and blocks redirects. */
internal class UrlConnectionTransport(
    private val connectTimeoutMillis: Int? = null,
    private val readTimeoutMillis: Int? = null,
) : FeedbackTransport {
    override suspend fun execute(request: FeedbackHttpRequest): FeedbackHttpResponse =
        withContext(Dispatchers.IO) {
            val connection = openConnection(
                request = request,
                connectTimeoutMs = connectTimeoutMillis ?: request.timeoutMillis,
                readTimeoutMs = readTimeoutMillis ?: request.timeoutMillis,
            )
            try {
                connection.setFixedLengthStreamingMode(request.bodySizeBytes)
                connection.outputStream.use { stream -> writeBody(request, stream) }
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

    private fun writeBody(request: FeedbackHttpRequest, stream: OutputStream) {
        val file = request.bodyFile
        if (file == null) {
            stream.write(request.body)
            request.onProgress?.invoke(1f)
            return
        }
        copyWithProgress(file, stream, request.bodySizeBytes, request.onProgress)
    }

    /** Stream a file and report about ten steps, then a final 1.0. */
    private fun copyWithProgress(
        file: File,
        out: OutputStream,
        total: Long,
        onProgress: ((Float) -> Unit)?,
    ) {
        var sent = 0L
        var lastStep = -1
        file.inputStream().use { input ->
            val buffer = ByteArray(COPY_BUFFER_BYTES)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                out.write(buffer, 0, read)
                sent += read
                if (onProgress != null && total > 0L) {
                    val step = ((sent * 10L) / total).toInt().coerceIn(0, 10)
                    if (step != lastStep) {
                        lastStep = step
                        onProgress((sent.toDouble() / total.toDouble()).toFloat().coerceIn(0f, 1f))
                    }
                }
            }
        }
        onProgress?.invoke(1f)
    }

    private fun openConnection(
        request: FeedbackHttpRequest,
        connectTimeoutMs: Int,
        readTimeoutMs: Int,
    ): HttpURLConnection =
        (URI.create(request.url).toURL().openConnection() as HttpURLConnection).apply {
            requestMethod = request.method
            doOutput = true
            instanceFollowRedirects = false
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            request.headers.forEach { (name, value) -> setRequestProperty(name, value) }
            request.contentType?.let { setRequestProperty("Content-Type", it) }
            setRequestProperty("User-Agent", USER_AGENT)
        }

    companion object {
        const val DEFAULT_TIMEOUT_MILLIS = 8_000
        const val MEDIA_TIMEOUT_MILLIS = 30_000
        private const val USER_AGENT = "FeedbackDuck/2 (android)"
        private const val COPY_BUFFER_BYTES = 64 * 1024
    }
}