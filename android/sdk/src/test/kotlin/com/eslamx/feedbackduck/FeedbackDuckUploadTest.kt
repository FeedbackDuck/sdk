package com.eslamx.feedbackduck

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The direct-to-R2 upload flow (Worker v4). Every case uses a fake transport. */
class FeedbackDuckUploadTest {
    private val diagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    private val fixedReportId = "3f0c9a5e-6b21-4c0d-9e77-2a4b8d1c5e90"
    private val fixedNow = 1_000_000L

    private fun report(
        message: String = "The folder list stays empty.",
        screenshotBytes: ByteArray? = null,
        voiceNote: VoiceNote? = null,
        videoClip: VideoClip? = null,
    ) = FeedbackReport(
        appId = "demo-android",
        reportId = fixedReportId,
        installId = "kM3nQ7pR2sT8vW1xY4zA6B",
        type = FeedbackType.BUG,
        message = message,
        diagnostics = diagnostics,
        screenshotBytes = screenshotBytes,
        voiceNote = voiceNote,
        videoClip = videoClip,
    )

    private fun videoFile(bytes: Int = 30): File =
        Files.createTempFile("fb-video", ".mp4").toFile().apply { writeBytes(ByteArray(bytes) { 0x33 }) }

    private fun videoClip(bytes: Int = 30, durationMs: Long = 5_000L): VideoClip =
        VideoClip(file = videoFile(bytes), durationMs = durationMs, sizeBytes = bytes.toLong())

    private fun client(
        worker: FakeWorker,
        clock: () -> Long = { fixedNow },
        isPublicRepo: Boolean = false,
    ) = FeedbackDuckClient(
        transport = worker,
        isPublicRepo = isPublicRepo,
        endpoint = TEST_ENDPOINT,
        clock = clock,
        backoff = { _ -> },
    )

    private fun uploadsRequests(worker: FakeWorker): List<FeedbackHttpRequest> =
        worker.requests.filter { it.url.endsWith("/v2/uploads") }

    @Test
    fun textOnlySendPostsJsonOnceWithoutMedia() = runBlocking {
        val worker = FakeWorker()
        val result = client(worker).send(report())

        assertTrue(result is FeedbackDuckResult.Delivered)
        assertEquals(1, worker.requests.size)
        val request = worker.requests.single()
        assertEquals("POST", request.method)
        assertEquals("https://feedback.example.com/v2/feedback", request.url)
        assertEquals("application/json", request.contentType)
        assertFalse(reportJsonObject(request).has("media"))
        assertEquals(0, worker.uploadsCalls)
        assertEquals(0, worker.putCalls)
    }

    @Test
    fun everyMediaKindUploadsInWireOrderAndTheReportNamesTheIds() = runBlocking {
        val worker = FakeWorker()
        val screenshot = ByteArray(10) { 0x11 }
        val voice = VoiceNote(ByteArray(20) { 0x22 }, durationMs = 2_000, dictated = false)
        val video = videoClip(bytes = 30)

        val result = client(worker).send(
            report(screenshotBytes = screenshot, voiceNote = voice, videoClip = video),
        )
        assertTrue(result is FeedbackDuckResult.Delivered)

        val uploadsRequest = uploadsRequests(worker).single()
        val uploadsJson = JSONObject(uploadsRequest.body.toString(Charsets.UTF_8))
        assertEquals(2, uploadsJson.getInt("v"))
        assertEquals("demo-android", uploadsJson.getString("appId"))
        assertEquals("kM3nQ7pR2sT8vW1xY4zA6B", uploadsJson.getString("installId"))
        assertEquals(fixedReportId, uploadsJson.getString("reportId"))

        val files = uploadsFiles(uploadsRequest)
        assertEquals(listOf("screenshot", "audio", "video"), files.map { it.getString("kind") })
        assertEquals(listOf(10, 20, 30), files.map { it.getInt("size") })
        assertEquals(listOf("image/jpeg", "audio/mp4", "video/mp4"), files.map { it.getString("type") })

        val puts = worker.putRequests()
        assertEquals(3, puts.size)
        assertEquals(listOf("PUT", "PUT", "PUT"), puts.map { it.method })
        assertTrue(puts.all { it.url.contains(".r2.cloudflarestorage.com/") })

        val byKind = puts.associateBy { it.url.substringAfterLast('/') }
        assertEquals(30_000, byKind.getValue("screenshot").timeoutMillis)
        assertEquals(30_000, byKind.getValue("audio").timeoutMillis)
        assertEquals(120_000, byKind.getValue("video").timeoutMillis)

        val expectedScreenshotHeaders =
            signedHeadersFor("screenshot", 10, "demo-android", fixedReportId) - "content-length"
        assertEquals(expectedScreenshotHeaders, byKind.getValue("screenshot").headers)
        assertTrue(puts.none { it.headers.keys.any { name -> name.equals("content-length", true) } })

        assertTrue(screenshot.contentEquals(byKind.getValue("screenshot").body))
        assertTrue(voice.m4aBytes.contentEquals(byKind.getValue("audio").body))
        assertEquals(video.file, byKind.getValue("video").bodyFile)
        assertEquals(30L, byKind.getValue("video").bodySizeBytes)

        val media = worker.lastReportJson().getJSONObject("media")
        val issued = worker.issuedIds.single()
        assertEquals(issued.getValue("screenshot"), media.getString("screenshot"))
        assertEquals(issued.getValue("audio"), media.getString("audio"))
        assertEquals(issued.getValue("video"), media.getString("video"))
        assertEquals(listOf("screenshot", "audio", "video"), media.keys().asSequence().toList())
    }

    @Test
    fun uploadsStatusMappingCoversEveryCode() = runBlocking {
        val cases = listOf(
            FeedbackHttpResponse(400, "{\"error\":\"invalid:screenshot\"}") to
                FeedbackDuckResult.Rejected(400, "screenshot"),
            FeedbackHttpResponse(400, "{\"error\":\"invalid:files\"}") to
                FeedbackDuckResult.Rejected(400, "files"),
            FeedbackHttpResponse(403, "{\"error\":\"app_not_allowed\"}") to FeedbackDuckResult.Disabled,
            FeedbackHttpResponse(403, "{\"error\":\"origin_not_allowed\"}") to FeedbackDuckResult.Disabled,
            FeedbackHttpResponse(403, "{\"error\":\"private_repo_only\"}") to FeedbackDuckResult.Disabled,
            FeedbackHttpResponse(429, "", retryAfterSeconds = 30) to FeedbackDuckResult.Retry(30),
            FeedbackHttpResponse(503, "{\"ok\":false,\"error\":\"uploads_not_configured\"}") to
                FeedbackDuckResult.MediaUnavailable,
            FeedbackHttpResponse(503, "{\"ok\":false,\"error\":\"upstream_failed\"}") to
                FeedbackDuckResult.Retry(null),
            FeedbackHttpResponse(500, "") to FeedbackDuckResult.Retry(null),
            FeedbackHttpResponse(502, "{\"ok\":false}") to FeedbackDuckResult.Retry(null),
            FeedbackHttpResponse(404, "") to FeedbackDuckResult.Unexpected(404),
            FeedbackHttpResponse(413, "") to FeedbackDuckResult.Unexpected(413),
            FeedbackHttpResponse(201, "{\"ok\":true}") to FeedbackDuckResult.Unexpected(201),
            FeedbackHttpResponse(201, "not json") to FeedbackDuckResult.Unexpected(201),
        )

        for ((response, expected) in cases) {
            val worker = FakeWorker(uploadsResponse = { response })
            val result = client(worker).send(report(screenshotBytes = ByteArray(4)))
            assertEquals("uploads answer $response", expected, result)
            assertEquals("uploads answer $response", 0, worker.putCalls)
            assertTrue("uploads answer $response", worker.reportRequests().isEmpty())
        }

        val offline = FakeWorker(uploadsResponse = { throw IOException("offline") })
        assertEquals(FeedbackDuckResult.Retry(null), client(offline).send(report(screenshotBytes = ByteArray(4))))
    }

    @Test
    fun putHandlesPreexistingObjectsRetriesAndExpiredUrls() = runBlocking {
        // 412 means the object already exists from an earlier attempt with the same URL.
        val preexisting = FakeWorker(putResponse = { FeedbackHttpResponse(412) })
        assertTrue(client(preexisting).send(report(screenshotBytes = ByteArray(4))) is FeedbackDuckResult.Delivered)

        // 500 twice, then 200: three PUT attempts for that file, one uploads call.
        val flaky = FakeWorker()
        var videoPuts = 0
        flaky.putResponse = { request ->
            if (request.url.endsWith("/video")) {
                videoPuts += 1
                if (videoPuts <= 2) FeedbackHttpResponse(500) else FeedbackHttpResponse(200)
            } else {
                FeedbackHttpResponse(200)
            }
        }
        assertTrue(client(flaky).send(report(videoClip = videoClip())) is FeedbackDuckResult.Delivered)
        assertEquals(3, videoPuts)
        assertEquals(1, flaky.uploadsCalls)

        // 403 asks for fresh URLs for the failed kind only, then PUTs again.
        val expired = FakeWorker()
        var firstVideoPut = true
        expired.putResponse = { request ->
            if (request.url.endsWith("/video") && firstVideoPut) {
                firstVideoPut = false
                FeedbackHttpResponse(403)
            } else {
                FeedbackHttpResponse(200)
            }
        }
        val refreshed = client(expired).send(
            report(screenshotBytes = ByteArray(4), videoClip = videoClip()),
        )
        assertTrue(refreshed is FeedbackDuckResult.Delivered)
        assertEquals(2, expired.uploadsCalls)
        assertEquals(1, expired.putRequestsFor("screenshot").size)
        assertEquals(2, expired.putRequestsFor("video").size)
        assertEquals(listOf("video"), uploadsFiles(uploadsRequests(expired).last()).map { it.getString("kind") })
        assertEquals(
            expired.issuedIds.last().getValue("video"),
            expired.lastReportJson().getJSONObject("media").getString("video"),
        )

        // A second 403 gives up and asks for one more report attempt later.
        val stale = FakeWorker(putResponse = { FeedbackHttpResponse(403) })
        assertEquals(FeedbackDuckResult.Retry(null), client(stale).send(report(videoClip = videoClip())))
        assertEquals(2, stale.uploadsCalls)
        assertTrue(stale.reportRequests().isEmpty())
    }

    @Test
    fun reportMissingMediaUploadsEverythingOnceMoreThenGivesUp() = runBlocking {
        val worker = FakeWorker()
        var posts = 0
        worker.reportResponse = {
            posts += 1
            if (posts == 1) {
                FeedbackHttpResponse(400, "{\"error\":\"missing:video\"}")
            } else {
                FeedbackHttpResponse(201, "{}")
            }
        }
        val result = client(worker).send(report(screenshotBytes = ByteArray(4), videoClip = videoClip()))
        assertTrue(result is FeedbackDuckResult.Delivered)
        assertEquals(2, worker.uploadsCalls)
        assertEquals(
            listOf("screenshot", "video"),
            uploadsFiles(uploadsRequests(worker)[1]).map { it.getString("kind") },
        )
        assertEquals(2, worker.reportRequests().size)
        assertEquals(
            worker.issuedIds[1].getValue("video"),
            worker.lastReportJson().getJSONObject("media").getString("video"),
        )

        val twice = FakeWorker()
        twice.reportResponse = { FeedbackHttpResponse(400, "{\"error\":\"missing:video\"}") }
        assertEquals(
            FeedbackDuckResult.Retry(null),
            client(twice).send(report(videoClip = videoClip())),
        )
        assertEquals(2, twice.uploadsCalls)
        assertEquals(2, twice.reportRequests().size)
    }

    @Test
    fun aRetryReusesTheUploadedIdsAndDeliveredDropsThem() = runBlocking {
        val worker = FakeWorker()
        var posts = 0
        worker.reportResponse = {
            posts += 1
            if (posts == 1) {
                FeedbackHttpResponse(429, "", retryAfterSeconds = 30)
            } else {
                FeedbackHttpResponse(201, "{}")
            }
        }
        val client = client(worker)
        val clip = videoClip()

        assertEquals(FeedbackDuckResult.Retry(30), client.send(report(videoClip = clip)))
        assertEquals(1, worker.uploadsCalls)
        assertEquals(1, worker.putCalls)

        assertTrue(client.send(report(videoClip = clip)) is FeedbackDuckResult.Delivered)
        assertEquals(1, worker.uploadsCalls)
        assertEquals(1, worker.putCalls)
        assertEquals(
            worker.issuedIds.single().getValue("video"),
            worker.lastReportJson().getJSONObject("media").getString("video"),
        )

        // The entry is gone after delivery. A new send of the same report uploads again.
        assertTrue(client.send(report(videoClip = clip)) is FeedbackDuckResult.Delivered)
        assertEquals(2, worker.uploadsCalls)
        assertEquals(2, worker.putCalls)
    }

    @Test
    fun theMemoryEntryDiesSeventyFiveMinutesAfterTheEarliestExpiry() = runBlocking {
        var now = fixedNow
        val worker = FakeWorker(expiresAt = Instant.ofEpochMilli(now + 60_000L).toString())
        var posts = 0
        worker.reportResponse = {
            posts += 1
            if (posts == 1) FeedbackHttpResponse(500, "") else FeedbackHttpResponse(201, "{}")
        }
        val client = client(worker, clock = { now })
        val clip = videoClip()

        assertEquals(FeedbackDuckResult.Retry(null), client.send(report(videoClip = clip)))
        assertEquals(1, worker.uploadsCalls)

        // Still inside the window: the IDs stay.
        now += 74L * 60L * 1000L
        assertTrue(client.send(report(videoClip = clip)) is FeedbackDuckResult.Delivered)
        assertEquals(1, worker.uploadsCalls)

        // Past the window: upload again.
        now += 2L * 60L * 1000L
        assertTrue(client.send(report(videoClip = clip)) is FeedbackDuckResult.Delivered)
        assertEquals(2, worker.uploadsCalls)
    }

    @Test
    fun videoCapsFailBeforeAnyNetworkCall() = runBlocking {
        val overCap = FakeWorker()
        assertEquals(
            FeedbackDuckResult.TooLarge,
            client(overCap).send(
                report(videoClip = VideoClip(videoFile(1), 5_000L, FeedbackLimits.MAX_VIDEO_BYTES + 1L)),
            ),
        )
        assertTrue(overCap.requests.isEmpty())

        val zeroSize = FakeWorker()
        assertEquals(
            FeedbackDuckResult.Rejected(400, "video"),
            client(zeroSize).send(report(videoClip = VideoClip(videoFile(1), 1_000L, 0L))),
        )
        assertTrue(zeroSize.requests.isEmpty())

        val zeroDuration = FakeWorker()
        assertEquals(
            FeedbackDuckResult.Rejected(400, "video"),
            client(zeroDuration).send(report(videoClip = VideoClip(videoFile(1), 0L, 1L))),
        )
        assertTrue(zeroDuration.requests.isEmpty())

        val tooLong = FakeWorker()
        assertEquals(
            FeedbackDuckResult.Rejected(400, "video"),
            client(tooLong).send(
                report(videoClip = VideoClip(videoFile(1), FeedbackLimits.MAX_VIDEO_DURATION_MS + 1L, 1L)),
            ),
        )
        assertTrue(tooLong.requests.isEmpty())
    }

    @Test
    fun aNonHttpsUploadUrlIsUnexpected() = runBlocking {
        val worker = FakeWorker(uploadUrl = { kind -> "http://insecure.example.com/$kind" })
        assertEquals(
            FeedbackDuckResult.Unexpected(201),
            client(worker).send(report(screenshotBytes = ByteArray(4))),
        )
        assertEquals(0, worker.putCalls)
    }

    @Test
    fun aPublicRepoDropsEveryMediaKindAndPostsTextOnly() = runBlocking {
        val worker = FakeWorker()
        val result = client(worker, isPublicRepo = true).send(
            report(
                screenshotBytes = ByteArray(4),
                voiceNote = VoiceNote(ByteArray(3), durationMs = 1_000, dictated = false),
                videoClip = videoClip(),
            ),
        )
        assertTrue(result is FeedbackDuckResult.Delivered)
        val request = worker.requests.single()
        assertTrue(request.url.endsWith("/v2/feedback"))
        assertFalse(reportJsonObject(request).has("media"))
        assertEquals(0, worker.uploadsCalls)
    }

    @Test
    fun videoProgressReachesOneAndOnlyTheVideoReportsIt() = runBlocking {
        val worker = FakeWorker()
        worker.putResponse = { request ->
            request.onProgress?.invoke(0.5f)
            request.onProgress?.invoke(1f)
            FeedbackHttpResponse(200)
        }
        val fractions = mutableListOf<Float>()
        val result = client(worker).send(
            report(
                screenshotBytes = ByteArray(4),
                voiceNote = VoiceNote(ByteArray(3), durationMs = 1_000, dictated = false),
                videoClip = videoClip(),
            ),
            onVideoProgress = { fraction -> fractions += fraction },
        )

        assertTrue(result is FeedbackDuckResult.Delivered)
        assertEquals(1f, fractions.last(), 0f)
        assertTrue(fractions.all { it in 0f..1f })
        assertEquals(1, worker.putRequests().count { it.onProgress != null })
        val videoPut = worker.putRequests().single { it.url.endsWith("/video") }
        assertTrue(videoPut.onProgress != null)
        assertNull(worker.putRequests().single { it.url.endsWith("/screenshot") }.onProgress)
    }
}