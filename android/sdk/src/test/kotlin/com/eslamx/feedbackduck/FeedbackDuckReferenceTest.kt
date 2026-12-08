package com.eslamx.feedbackduck

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Base64
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedbackDuckReferenceTest {
    private val diagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.4.0",
        build = "241",
        locale = "en-US",
    )

    private fun report(
        message: String = "The folder list stays empty.",
        title: String? = null,
        email: String? = null,
    ) = FeedbackReport(
        appId = "demo-android",
        reportId = "3f0c9a5e-6b21-4c0d-9e77-2a4b8d1c5e90",
        installId = "kM3nQ7pR2sT8vW1xY4zA6B",
        type = FeedbackType.BUG,
        message = message,
        title = title,
        email = email,
        diagnostics = diagnostics,
    )

    private fun tempStore(): Pair<FeedbackDuckDraftStore, File> {
        val directory = Files.createTempDirectory("feedback-duck").toFile()
        return FeedbackDuckDraftStore(directory) to directory
    }

    @Test
    fun payloadCarriesEveryContractField() {
        val json = report(title = "Sync fails", email = "user@example.com").toJson()
        assertTrue(json.startsWith("{"))
        assertTrue(json.contains("\"v\":2"))
        assertTrue(json.contains("\"appId\":\"demo-android\""))
        assertTrue(json.contains("\"type\":\"bug\""))
        assertTrue(json.contains("\"platform\":\"android\""))
        assertTrue(json.contains("\"locale\":\"en-US\""))
        assertTrue(json.contains("\"title\":\"Sync fails\""))
        assertTrue(json.contains("\"email\":\"user@example.com\""))
    }

    @Test
    fun payloadDropsEmptyOptionalFields() {
        val json = report(title = "   ", email = "").toJson()
        assertFalse(json.contains("\"title\""))
        assertFalse(json.contains("\"email\""))
    }

    @Test
    fun payloadEscapesText() {
        val json = report(message = "He said \"stop\"\nand left\\").toJson()
        assertTrue(json.contains("He said \\\"stop\\\"\\nand left\\\\"))
    }

    @Test
    fun payloadKeepsSurrogatePairsAndEscapesLineSeparators() {
        val json = report(message = "ok \uD83D\uDE00\u2028mid\u2029end").toJson()
        assertTrue(json.contains("\uD83D\uDE00"))
        assertTrue(json.contains("\\u2028"))
        assertTrue(json.contains("\\u2029"))
    }

    @Test
    fun validationTrimsWhitespaceAndByteOrderMark() {
        assertEquals("hello", report(message = "\uFEFF  hello \uFEFF\n").normalized().message)
        assertEquals(FeedbackProblem.EMPTY_MESSAGE, report(message = "\uFEFF  \n").validationProblem())
    }

    @Test
    fun validationRejectsEmptyAndLongMessages() {
        assertEquals(FeedbackProblem.EMPTY_MESSAGE, report(message = "   ").validationProblem())
        assertEquals(
            FeedbackProblem.MESSAGE_TOO_LONG,
            report(message = "a".repeat(FeedbackLimits.MAX_MESSAGE + 1)).validationProblem(),
        )
        assertNull(report().validationProblem())
    }

    @Test
    fun fiveThousandEmojiPassTheLengthLimitButFailTheBodyLimit() {
        val emoji = "\uD83D\uDE00"
        assertEquals(5000, FeedbackLimits.codePointCount(emoji.repeat(5000)))
        assertEquals(FeedbackProblem.BODY_TOO_LARGE, report(message = emoji.repeat(5000)).validationProblem())
    }

    @Test
    fun combiningMarksCountAsCodePoints() {
        val message = "a\u0301".repeat(3000)
        assertEquals(6000, FeedbackLimits.codePointCount(message))
        assertEquals(FeedbackProblem.MESSAGE_TOO_LONG, report(message = message).validationProblem())
    }

    @Test
    fun clampNeverSplitsASurrogatePair() {
        val clamped = FeedbackLimits.clamp("\uD83D\uDE00".repeat(5), 3)
        assertEquals(3, FeedbackLimits.codePointCount(clamped))
        assertEquals("\uD83D\uDE00".repeat(3), clamped)
    }

    @Test
    fun statusCodeMappingFollowsTheContract() {
        assertEquals(
            FeedbackDuckResult.Delivered("local", "https://github.com/o/r/issues/1"),
            FeedbackDuckResult.fromStatus(
                status = 201,
                body = "{\"ok\":true,\"reportId\":\"id-1\",\"issueUrl\":\"https://github.com/o/r/issues/1\"}",
                retryAfterSeconds = null,
                fallbackReportId = "local",
            ),
        )
        assertEquals(
            FeedbackDuckResult.Rejected(400, "message"),
            FeedbackDuckResult.fromStatus(400, "{\"ok\":false,\"error\":\"invalid:message\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Rejected(400, null),
            FeedbackDuckResult.fromStatus(400, "{\"ok\":false,\"error\":\"rate_limited\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Disabled,
            FeedbackDuckResult.fromStatus(403, "{\"ok\":false,\"error\":\"app_not_allowed\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.TooLarge,
            FeedbackDuckResult.fromStatus(413, "{\"ok\":false,\"error\":\"payload_too_large\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Retry(12),
            FeedbackDuckResult.fromStatus(429, "{\"ok\":false,\"error\":\"rate_limited\"}", 12, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Retry(60),
            FeedbackDuckResult.fromStatus(429, "{\"ok\":false,\"error\":\"rate_limited\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Retry(null),
            FeedbackDuckResult.fromStatus(502, "{\"ok\":false,\"error\":\"upstream_failed\"}", null, "local"),
        )
        assertEquals(
            FeedbackDuckResult.Retry(null),
            FeedbackDuckResult.fromStatus(0, "", null, "local"),
        )
        assertEquals(FeedbackDuckResult.Unexpected(404), FeedbackDuckResult.fromStatus(404, "", null, "local"))
        assertEquals(FeedbackDuckResult.Unexpected(418), FeedbackDuckResult.fromStatus(418, "", null, "local"))
    }

    @Test
    fun retryIsTheOnlyRetryableResult() {
        assertTrue(FeedbackDuckResult.Retry(null).isRetryable)
        assertTrue(FeedbackDuckResult.Retry(60).isRetryable)
        assertFalse(FeedbackDuckResult.Delivered("id", null).isRetryable)
        assertFalse(FeedbackDuckResult.Rejected(400, "message").isRetryable)
        assertFalse(FeedbackDuckResult.Disabled.isRetryable)
        assertFalse(FeedbackDuckResult.MediaUnavailable.isRetryable)
        assertFalse(FeedbackDuckResult.TooLarge.isRetryable)
        assertFalse(FeedbackDuckResult.Unexpected(404).isRetryable)
    }

    @Test
    fun successFallsBackToTheLocalReportId() {
        val result = FeedbackDuckResult.fromStatus(201, "{\"ok\":true}", null, "local-id")
        assertEquals(FeedbackDuckResult.Delivered("local-id", null), result)
    }

    @Test
    fun sendMapsThrownExceptionsToRetry() = runBlocking {
        val failures = listOf(IOException("offline"), SecurityException("permission"), IllegalArgumentException("bad"))
        for (failure in failures) {
            val result = FeedbackDuckClient(FeedbackTransport { _ -> throw failure }, endpoint = TEST_ENDPOINT).send(report())
            assertEquals(FeedbackDuckResult.Retry(null), result)
        }
    }

    @Test
    fun sendRejectsAnOversizedBodyBeforeTheTransport() = runBlocking {
        var calls = 0
        val client = FeedbackDuckClient(
            FeedbackTransport { _ ->
                calls += 1
                FeedbackHttpResponse(201, "{\"ok\":true}")
            },
            endpoint = TEST_ENDPOINT,
        )
        val result = client.send(report(message = "\uD83D\uDE00".repeat(5000)))
        assertEquals(FeedbackDuckResult.TooLarge, result)
        assertEquals(0, calls)
    }

    @Test
    fun publicRepoStripsEmailAndThePreviewOmitsIt() {
        val full = report(email = "user@example.com", title = "Sync fails")
        val public = full.forRepo(isPublicRepo = true)
        assertNull(public.email)
        val json = public.toJson()
        assertFalse(json.contains("\"email\""))

        val preview = full.preview(isPublicRepo = true)
        assertFalse(preview.rows.any { it.field == FeedbackDuckPreviewField.EMAIL })
        assertFalse(preview.exactJson.contains("user@example.com"))
    }

    @Test
    fun previewExactTextOmitsIdentifiersAndMediaBytes() {
        val dummyScreenshotBytes = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        val dummyScreenshotB64 = Base64.getEncoder().encodeToString(dummyScreenshotBytes)
        val preview = report(title = "Sync fails", email = "user@example.com")
            .copy(
                screenshotBytes = dummyScreenshotBytes,
                voiceNote = VoiceNote(byteArrayOf(1, 2, 3), durationMs = 2_000, dictated = false),
            )
            .preview(isPublicRepo = false)
        assertTrue(preview.rows.any { it.field == FeedbackDuckPreviewField.EMAIL })
        assertFalse(preview.rows.any { it.value.contains(dummyScreenshotB64) })
        assertTrue(preview.exactJson.contains("\"message\""))
        assertTrue(preview.exactJson.contains("user@example.com"))
        assertFalse(preview.exactJson.contains("installId"))
        assertFalse(preview.exactJson.contains("reportId"))
        assertFalse(preview.exactJson.contains("screenshot"))
        assertFalse(preview.exactJson.contains("voiceNote"))
        assertFalse(preview.exactJson.contains(dummyScreenshotB64))
        assertTrue(preview.exactJson.contains("\n  \"appId\": "))
    }

    @Test
    fun draftSurvivesASaveAndLoad() {
        val (store, _) = tempStore()
        val draft = FeedbackDuckDraft(
            report = report(title = "Sync fails"),
            createdAtMillis = 1_000L,
            attemptCount = 1,
            lastResultRetryable = true,
        )
        store.save(draft)
        val loaded = store.load()
        assertTrue(loaded is FeedbackDuckDraftLoad.Found)
        assertEquals(draft.report, (loaded as FeedbackDuckDraftLoad.Found).draft.report)
        assertEquals(1_000L, loaded.draft.createdAtMillis)
        assertTrue(loaded.draft.shouldRetryOnLaunch())
    }

    @Test
    fun launchRetryNeedsARetryableLastResult() {
        val fresh = FeedbackDuckDraft(report = report(), createdAtMillis = 0L)
        assertFalse(fresh.shouldRetryOnLaunch())
        val failed = fresh.withAttempt(retryable = false)
        assertFalse(failed.shouldRetryOnLaunch())
        val retryable = fresh.withAttempt(retryable = true)
        assertTrue(retryable.shouldRetryOnLaunch())
    }

    @Test
    fun clearDraftKeepsADraftWithAnotherId() {
        val (store, _) = tempStore()
        store.save(FeedbackDuckDraft(report = report(), createdAtMillis = 1L))
        assertFalse(store.clearDraft("another-report-id"))
        assertTrue(store.load() is FeedbackDuckDraftLoad.Found)
        assertTrue(store.clearDraft(report().reportId))
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun installIdIsStableUrlSafeAndTwentyTwoCharacters() {
        val (store, _) = tempStore()
        val first = store.installId()
        val second = store.installId()
        assertEquals(first, second)
        assertEquals(22, first.length)
        assertTrue(first.matches(Regex("^[A-Za-z0-9_-]+$")))
    }

    @Test
    fun corruptDraftIsQuarantined() {
        val (store, directory) = tempStore()
        File(directory, FeedbackDuckDraftStore.DRAFT_FILE).writeText("{not json", Charsets.UTF_8)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        assertTrue(File(directory, FeedbackDuckDraftStore.DRAFT_FILE + ".corrupt").exists())
    }

    @Test
    fun readErrorReturnsUnknownAndKeepsTheFile() {
        val (store, directory) = tempStore()
        val blocked = File(directory, FeedbackDuckDraftStore.DRAFT_FILE)
        assertTrue(blocked.mkdir())
        assertEquals(FeedbackDuckDraftLoad.Unknown, store.load())
        assertTrue(blocked.isDirectory)
        assertFalse(File(directory, FeedbackDuckDraftStore.DRAFT_FILE + ".corrupt").exists())
        // Refuses writes for the rest of the session even if blocked directory is removed.
        assertEquals(SaveResult.NotSaved, store.save(FeedbackDuckDraft(report = report(), createdAtMillis = 1L)))
        assertTrue(blocked.isDirectory)
        assertTrue(blocked.delete())
        assertEquals(SaveResult.NotSaved, store.save(FeedbackDuckDraft(report = report(), createdAtMillis = 1L)))
        assertFalse(File(directory, FeedbackDuckDraftStore.DRAFT_FILE).exists())
    }

    @Test
    fun newerSchemaVersionReturnsUnknownIsNotQuarantinedAndRefusesWrites() {
        val (store, directory) = tempStore()
        val futureJson = "{\"schemaVersion\":5,\"installId\":\"kM3nQ7pR2sT8vW1xY4zA6B\"}"
        val file = File(directory, FeedbackDuckDraftStore.DRAFT_FILE)
        file.writeText(futureJson, Charsets.UTF_8)

        assertEquals(FeedbackDuckDraftLoad.Unknown, store.load())
        assertTrue(file.exists())
        assertEquals(futureJson, file.readText(Charsets.UTF_8))
        assertFalse(File(directory, FeedbackDuckDraftStore.DRAFT_FILE + ".corrupt").exists())

        assertEquals(SaveResult.NotSaved, store.save(FeedbackDuckDraft(report = report(), createdAtMillis = 1L)))
        assertFalse(store.clearDraft(report().reportId))
        assertFalse(store.discardDraft())
        assertEquals(futureJson, file.readText(Charsets.UTF_8))
    }

    @Test
    fun draftV1AndV2MigrateIntoV4WithScreenshotAndVoiceNote() {
        val (store, directory) = tempStore()
        val v1Report = report(title = "From v1")
        val file = File(directory, FeedbackDuckDraftStore.DRAFT_FILE)

        val v1Json = FeedbackJson.stringify(
            JsonValue.ObjectValue(
                linkedMapOf(
                    "schemaVersion" to JsonValue.IntValue(1L),
                    "installId" to JsonValue.TextValue(v1Report.installId),
                    "draft" to JsonValue.ObjectValue(
                        linkedMapOf(
                            "createdAtMillis" to JsonValue.IntValue(1234L),
                            "attemptCount" to JsonValue.IntValue(1L),
                            "lastResultRetryable" to JsonValue.BoolValue(true),
                            "report" to FeedbackJson.reportValue(v1Report),
                        ),
                    ),
                ),
            ),
        )
        file.writeText(v1Json, Charsets.UTF_8)

        val loadedV1 = store.load() as FeedbackDuckDraftLoad.Found
        assertEquals(v1Report, loadedV1.draft.report)
        assertNull(loadedV1.draft.report.screenshotBytes)
        assertNull(loadedV1.draft.report.voiceNote)

        // Legacy v2 file storing base64 screenshot inside draft.report
        val screenshotRaw = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        val screenshotB64 = Base64.getEncoder().encodeToString(screenshotRaw)
        val v2ReportMap = LinkedHashMap(FeedbackJson.reportValue(v1Report).values).apply {
            this["v"] = JsonValue.IntValue(1L)
            this["screenshot"] = JsonValue.TextValue(screenshotB64)
        }
        val v2Json = FeedbackJson.stringify(
            JsonValue.ObjectValue(
                linkedMapOf(
                    "schemaVersion" to JsonValue.IntValue(2L),
                    "installId" to JsonValue.TextValue(v1Report.installId),
                    "draft" to JsonValue.ObjectValue(
                        linkedMapOf(
                            "createdAtMillis" to JsonValue.IntValue(1500L),
                            "attemptCount" to JsonValue.IntValue(1L),
                            "lastResultRetryable" to JsonValue.BoolValue(true),
                            "report" to JsonValue.ObjectValue(v2ReportMap),
                        ),
                    ),
                ),
            ),
        )
        file.writeText(v2Json, Charsets.UTF_8)
        val loadedV2 = FeedbackDuckDraftStore(directory).load() as FeedbackDuckDraftLoad.Found
        assertTrue(screenshotRaw.contentEquals(loadedV2.draft.report.screenshotBytes!!))

        // Save v4 with screenshot + voiceNote
        val voice = VoiceNote(
            m4aBytes = byteArrayOf(0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70),
            durationMs = 4200,
            dictated = true,
        )
        val v3Report = v1Report.copy(
            screenshotBytes = screenshotRaw,
            voiceNote = voice,
            dictated = true,
        )
        assertEquals(SaveResult.Saved, store.save(FeedbackDuckDraft(report = v3Report, createdAtMillis = 2000L)))

        val savedText = file.readText(Charsets.UTF_8)
        assertTrue(savedText.contains("\"schemaVersion\":4"))
        val savedRoot = FeedbackJson.parseObject(savedText)!!
        val savedDraftObj = FeedbackJson.objectField(savedRoot, "draft")!!
        val savedReportObj = FeedbackJson.objectField(savedDraftObj, "report")!!
        assertNull(FeedbackJson.objectField(savedReportObj, "screenshot"))

        val loadedV4 = FeedbackDuckDraftStore(directory).load() as FeedbackDuckDraftLoad.Found
        assertTrue(screenshotRaw.contentEquals(loadedV4.draft.report.screenshotBytes!!))
        assertEquals(voice, loadedV4.draft.report.voiceNote)
        assertEquals(true, loadedV4.draft.report.dictated)
    }

    @Test
    fun requestJsonKeeps16384RuleWithoutMediaAndStripsOnPublicRepo() {
        val dummyScreenshot = ByteArray(400_000) { 0x11 }
        val dummyVoice = VoiceNote(ByteArray(300_000) { 0x22 }, durationMs = 5_000, dictated = true)
        val validWithMedia = report(message = "a".repeat(5000)).copy(
            dictated = true,
            screenshotBytes = dummyScreenshot,
            voiceNote = dummyVoice,
        )
        assertNull(validWithMedia.validationProblem(isPublicRepo = false))
        assertTrue(validWithMedia.bodySizeBytes() <= FeedbackLimits.MAX_BODY_BYTES)
        assertFalse(validWithMedia.toJson().contains("\"screenshot\""))
        assertTrue(validWithMedia.toJson().contains("\"dictated\":true"))

        val publicReport = validWithMedia.forRepo(isPublicRepo = true)
        assertNull(publicReport.screenshotBytes)
        assertNull(publicReport.voiceNote)
        assertNull(publicReport.dictated)
        assertFalse(publicReport.toJson().contains("\"screenshot\""))
        assertFalse(publicReport.toJson().contains("\"dictated\""))
    }

    @Test
    fun reportPostUses8sWithoutMediaAnd30sWithMedia() = runBlocking {
        val worker = FakeWorker()
        val client = FeedbackDuckClient(worker, endpoint = TEST_ENDPOINT)
        client.send(report())
        client.send(report().copy(screenshotBytes = byteArrayOf(1, 2, 3, 4)))
        client.send(report().copy(voiceNote = VoiceNote(byteArrayOf(5, 6, 7), durationMs = 1_500, dictated = false)))

        assertEquals(
            listOf(8_000, 30_000, 30_000),
            worker.reportRequests().map { it.timeoutMillis },
        )
        assertEquals(
            listOf(
                "https://feedback.example.com/v2/feedback",
                "https://feedback.example.com/v2/feedback",
                "https://feedback.example.com/v2/feedback",
            ),
            worker.reportRequests().map { it.url },
        )
        // Each media send asks for URLs first, then PUTs the bytes.
        assertEquals(2, worker.uploadsCalls)
        assertEquals(listOf(30_000, 30_000), worker.putRequests().map { it.timeoutMillis })
    }

    @Test
    fun saveFailureDoesNotThrowAndInstallIdStaysStableInMemory() {
        val blockerFile = Files.createTempFile("feedback-duck-blocker", ".tmp").toFile()
        val store = FeedbackDuckDraftStore(blockerFile)

        val firstId = store.installId()
        val secondId = store.installId()
        assertEquals(firstId, secondId)
        assertEquals(22, firstId.length)

        val saveResult = store.save(FeedbackDuckDraft(report = report(), createdAtMillis = 1L))
        assertEquals(SaveResult.NotSaved, saveResult)
    }

    @Test
    fun singleFileMigrationFoldsLegacyInstallIdAndDraftAndPreservesInstallIdOnClear() {
        val directory = Files.createTempDirectory("feedback-duck-migrate").toFile()
        val legacyInstallId = "legacyInstallId1234567"
        val legacyIdFile = File(directory, FeedbackDuckDraftStore.INSTALL_ID_FILE)
        legacyIdFile.writeText(legacyInstallId, Charsets.UTF_8)

        val legacyReport = report(title = "Old format").copy(installId = legacyInstallId)
        val legacyDraftJson = FeedbackJson.stringify(
            JsonValue.ObjectValue(
                linkedMapOf(
                    "schemaVersion" to JsonValue.IntValue(1L),
                    "createdAtMillis" to JsonValue.IntValue(500L),
                    "attemptCount" to JsonValue.IntValue(2L),
                    "lastResultRetryable" to JsonValue.BoolValue(true),
                    "report" to FeedbackJson.reportValue(legacyReport),
                ),
            ),
        )
        File(directory, FeedbackDuckDraftStore.DRAFT_FILE).writeText(legacyDraftJson, Charsets.UTF_8)

        val store = FeedbackDuckDraftStore(directory)
        val loaded = store.load()
        assertTrue(loaded is FeedbackDuckDraftLoad.Found)
        assertEquals(legacyReport, (loaded as FeedbackDuckDraftLoad.Found).draft.report)
        assertEquals(legacyInstallId, store.installId())
        assertFalse(legacyIdFile.exists())

        // Clearing the draft removes only the draft slot and keeps installId in the same single file.
        assertTrue(store.clearDraft(legacyReport.reportId))
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        val freshStore = FeedbackDuckDraftStore(directory)
        assertEquals(legacyInstallId, freshStore.installId())
    }

    @Test
    fun singleFileMigrationWorksWhenOnlyLegacyInstallIdFileExists() {
        val directory = Files.createTempDirectory("feedback-duck-migrate-id").toFile()
        val legacyInstallId = "onlyLegacyInstallId123"
        val legacyIdFile = File(directory, FeedbackDuckDraftStore.INSTALL_ID_FILE)
        legacyIdFile.writeText(legacyInstallId, Charsets.UTF_8)

        val store = FeedbackDuckDraftStore(directory)
        assertEquals(legacyInstallId, store.installId())
        assertFalse(legacyIdFile.exists())
        assertTrue(File(directory, FeedbackDuckDraftStore.DRAFT_FILE).exists())
        assertEquals(legacyInstallId, FeedbackDuckDraftStore(directory).installId())
    }

    @Test
    fun recordAttemptAppliesOnlyToMatchingReportId() {
        val (store, _) = tempStore()
        val first = FeedbackDuckDraft(report = report(message = "first"), createdAtMillis = 1L)
        store.save(first)

        assertFalse(store.recordAttemptIfMatching("other-id", retryable = true))
        val unchanged = (store.load() as FeedbackDuckDraftLoad.Found).draft
        assertEquals(0, unchanged.attemptCount)

        assertTrue(store.recordAttemptIfMatching(first.report.reportId, retryable = true))
        val updated = (store.load() as FeedbackDuckDraftLoad.Found).draft
        assertEquals(1, updated.attemptCount)
        assertTrue(updated.shouldRetryOnLaunch())
    }
}
