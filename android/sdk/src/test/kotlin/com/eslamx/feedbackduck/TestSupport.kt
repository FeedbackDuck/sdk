package com.eslamx.feedbackduck

import android.graphics.Bitmap
import android.os.Handler
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.Window
import org.json.JSONObject

/** A neutral https base URL for tests. Tests use a fake transport and never call a real network. */
internal const val TEST_ENDPOINT: String = "https://feedback.example.com"

/** A neutral presigned upload origin. It is not the endpoint host, like R2 (wire flow rule 3). */
internal const val TEST_UPLOAD_BASE_URL: String =
    "https://0123456789abcdef0123456789abcdef.r2.cloudflarestorage.com/feedback-duck"

/**
 * Fake copy requester. Each callback fills or checks its bitmap and returns a copy code.
 * The defaults succeed and leave the bitmaps untouched.
 */
internal class FakePixelCopyRequester(
    private val onWindow: (destBitmap: Bitmap, onResult: (Int) -> Unit) -> Unit = { _, onResult ->
        onResult(PixelCopy.SUCCESS)
    },
    private val onSurface: (surfaceView: SurfaceView, destBitmap: Bitmap, onResult: (Int) -> Unit) -> Unit =
        { _, _, onResult -> onResult(PixelCopy.SUCCESS) },
) : SurfacePixelCopyRequester {
    var windowCopyCount = 0
        private set

    var surfaceCopyCount = 0
        private set

    override fun requestWindow(
        window: Window,
        destBitmap: Bitmap,
        handler: Handler,
        onResult: (Int) -> Unit,
    ) {
        windowCopyCount += 1
        onWindow(destBitmap, onResult)
    }

    override fun requestSurface(
        surfaceView: SurfaceView,
        destBitmap: Bitmap,
        handler: Handler,
        onResult: (Int) -> Unit,
    ) {
        surfaceCopyCount += 1
        onSurface(surfaceView, destBitmap, onResult)
    }
}

/** A fake requester whose window copy runs [onWindow]. Surface copies succeed untouched. */
internal fun windowCopyRequester(
    onWindow: (destBitmap: Bitmap, onResult: (Int) -> Unit) -> Unit,
): SurfacePixelCopyRequester = FakePixelCopyRequester(onWindow = onWindow)

/** A date far in the future, so a signed URL never expires during a test. */
internal const val TEST_UPLOAD_EXPIRES_AT: String = "2099-01-01T00:00:00.000Z"

/** A 32-hex media ID the fake Worker issues, in wire order. */
internal fun testMediaId(index: Int): String = index.toString(16).padStart(32, '0')

/** The exact media JSON body of a report POST. */
internal fun reportJsonString(request: FeedbackHttpRequest): String {
    check(request.method == "POST") { "Not a POST: ${request.method} ${request.url}" }
    check(request.url.endsWith("/v2/feedback")) { "Not a report POST: ${request.url}" }
    return request.body.toString(Charsets.UTF_8)
}

internal fun reportJsonObject(request: FeedbackHttpRequest): JSONObject = JSONObject(reportJsonString(request))

/** The `files` array of a `/v2/uploads` request, in wire order. */
internal fun uploadsFiles(request: FeedbackHttpRequest): List<JSONObject> {
    check(request.url.endsWith("/v2/uploads")) { "Not an uploads POST: ${request.url}" }
    val files = JSONObject(request.body.toString(Charsets.UTF_8)).getJSONArray("files")
    return (0 until files.length()).map { files.getJSONObject(it) }
}

/** Every signed header the first uploads answer carries, minus `content-length`. */
internal fun signedHeadersFor(kind: String, size: Int, appId: String, reportId: String): Map<String, String> {
    val contentType = when (kind) {
        "screenshot" -> "image/jpeg"
        "audio" -> "audio/mp4"
        else -> "video/mp4"
    }
    return mapOf(
        "content-type" to contentType,
        "if-none-match" to "*",
        "x-amz-meta-app-id" to appId,
        "x-amz-meta-report-id" to reportId,
        "content-length" to size.toString(),
    )
}

/**
 * A fake Worker v4. `/v2/uploads` signs one https URL per file, each PUT succeeds, and
 * `/v2/feedback` accepts the report. A test overrides one answer at a time.
 */
internal class FakeWorker(
    var reportResponse: (FeedbackHttpRequest) -> FeedbackHttpResponse = { FeedbackHttpResponse(201, "{}") },
    var uploadsResponse: ((FeedbackHttpRequest) -> FeedbackHttpResponse)? = null,
    var putResponse: (FeedbackHttpRequest) -> FeedbackHttpResponse = { FeedbackHttpResponse(200) },
    var expiresAt: String = TEST_UPLOAD_EXPIRES_AT,
    var uploadUrl: (String) -> String = { kind -> "$TEST_UPLOAD_BASE_URL/$kind" },
) : FeedbackTransport {
    val requests = mutableListOf<FeedbackHttpRequest>()

    /** The IDs of every uploads answer, in call order. */
    val issuedIds = mutableListOf<Map<String, String>>()

    var uploadsCalls = 0
        private set

    var putCalls = 0
        private set

    private var nextId = 0

    override suspend fun execute(request: FeedbackHttpRequest): FeedbackHttpResponse {
        requests += request
        return when {
            request.method == "PUT" -> {
                putCalls += 1
                putResponse(request)
            }
            request.url.endsWith("/v2/uploads") -> {
                uploadsCalls += 1
                uploadsResponse?.invoke(request) ?: signedUploads(request)
            }
            else -> reportResponse(request)
        }
    }

    fun reportRequests(): List<FeedbackHttpRequest> = requests.filter { it.url.endsWith("/v2/feedback") }

    fun putRequests(): List<FeedbackHttpRequest> = requests.filter { it.method == "PUT" }

    fun putRequestsFor(kind: String): List<FeedbackHttpRequest> =
        putRequests().filter { it.url.endsWith("/$kind") }

    fun lastReportJson(): JSONObject = reportJsonObject(reportRequests().last())

    private fun signedUploads(request: FeedbackHttpRequest): FeedbackHttpResponse {
        val files = uploadsFiles(request)
        val body = JSONObject(request.body.toString(Charsets.UTF_8))
        val ids = linkedMapOf<String, String>()
        val uploads = files.map { file ->
            val kind = file.getString("kind")
            val id = testMediaId(nextId)
            nextId += 1
            ids[kind] = id
            JSONObject(
                linkedMapOf(
                    "kind" to kind,
                    "id" to id,
                    "url" to uploadUrl(kind),
                    "method" to "PUT",
                    "headers" to JSONObject(
                        signedHeadersFor(
                            kind = kind,
                            size = file.getInt("size"),
                            appId = body.getString("appId"),
                            reportId = body.getString("reportId"),
                        ),
                    ),
                    "expiresAt" to expiresAt,
                ),
            )
        }
        issuedIds += ids
        return FeedbackHttpResponse(201, JSONObject(mapOf("ok" to true, "uploads" to uploads)).toString())
    }
}