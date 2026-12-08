package com.eslamx.feedbackduck

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Draft schema 4: the clip is a sidecar `.mp4` and the JSON keeps a relative name only. */
class FeedbackDuckScreenVideoDraftTest {
    private val diagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    private fun tempDirectory(): File = Files.createTempDirectory("feedback-duck-video-draft").toFile()

    private fun store(directory: File): FeedbackDuckDraftStore = FeedbackDuckDraftStore(directory, clock = { 1_000L })

    private fun report(
        message: String = "The steps fail at step 3",
        videoClip: VideoClip? = null,
    ) = FeedbackReport(
        appId = "demo-android",
        reportId = "3f0c9a5e-6b21-4c0d-9e77-2a4b8d1c5e90",
        installId = "kM3nQ7pR2sT8vW1xY4zA6B",
        type = FeedbackType.BUG,
        message = message,
        diagnostics = diagnostics,
        videoClip = videoClip,
    )

    private fun clipIn(directory: File, bytes: Int = 64, durationMs: Long = 4_000L): VideoClip {
        val file = File(directory, "capture.mp4").apply {
            writeBytes(ByteArray(bytes) { 0x44 })
        }
        return VideoClip(file = file, durationMs = durationMs, sizeBytes = bytes.toLong())
    }

    @Test
    fun videoClipRoundTripsWithARelativeNameOnly() {
        val directory = tempDirectory()
        val store = store(directory)
        val adopted = store.adoptVideoClip(clipIn(directory))
        assertNotNull(adopted)
        val clip = adopted!!
        assertEquals(directory, clip.file.parentFile)
        assertEquals(SaveResult.Saved, store.save(FeedbackDuckDraft(report = report(videoClip = clip), createdAtMillis = 5L)))

        val text = File(directory, FeedbackDuckDraftStore.DRAFT_FILE).readText(Charsets.UTF_8)
        assertTrue(text.contains("\"schemaVersion\":4"))
        assertTrue(text.contains("\"video\""))
        assertFalse(text.contains(directory.absolutePath))

        val loaded = store(directory).load() as FeedbackDuckDraftLoad.Found
        val video = loaded.draft.report.videoClip
        assertNotNull(video)
        assertEquals(clip.file, video!!.file)
        assertEquals(4_000L, video.durationMs)
        assertEquals(64L, video.sizeBytes)
    }

    @Test
    fun adoptMovesTheTemporaryFileIntoTheDraftFolder() {
        val directory = tempDirectory()
        val cache = tempDirectory()
        val store = store(directory)
        val temporary = clipIn(cache, bytes = 32)

        val adopted = store.adoptVideoClip(temporary)!!

        assertFalse(temporary.file.exists())
        assertTrue(adopted.file.isFile)
        assertEquals(directory, adopted.file.parentFile)
        assertEquals(32L, adopted.sizeBytes)
        assertTrue(adopted.file.name.startsWith(FeedbackDuckDraftStore.VIDEO_FILE_PREFIX))
    }

    @Test
    fun schemaThreeDraftWithoutAVideoStillLoads() {
        val directory = tempDirectory()
        val legacyReport = report()
        val json = FeedbackJson.stringify(
            JsonValue.ObjectValue(
                linkedMapOf(
                    "schemaVersion" to JsonValue.IntValue(3L),
                    "installId" to JsonValue.TextValue(legacyReport.installId),
                    "draft" to JsonValue.ObjectValue(
                        linkedMapOf(
                            "createdAtMillis" to JsonValue.IntValue(1234L),
                            "attemptCount" to JsonValue.IntValue(0L),
                            "lastResultRetryable" to JsonValue.BoolValue(false),
                            "report" to FeedbackJson.reportValue(legacyReport),
                        ),
                    ),
                ),
            ),
        )
        File(directory, FeedbackDuckDraftStore.DRAFT_FILE).writeText(json, Charsets.UTF_8)

        val loaded = store(directory).load() as FeedbackDuckDraftLoad.Found
        assertNull(loaded.draft.report.videoClip)
        assertEquals("The steps fail at step 3", loaded.draft.report.message)
    }

    @Test
    fun missingSidecarDropsTheClipSilently() {
        val directory = tempDirectory()
        val store = store(directory)
        val clip = store.adoptVideoClip(clipIn(directory))!!
        store.save(FeedbackDuckDraft(report = report(videoClip = clip), createdAtMillis = 5L))
        assertTrue(clip.file.delete())

        val loaded = store.load() as FeedbackDuckDraftLoad.Found
        assertNull(loaded.draft.report.videoClip)
        assertEquals("The steps fail at step 3", loaded.draft.report.message)
    }

    @Test
    fun clearDraftOnSendDeletesTheSidecar() {
        val directory = tempDirectory()
        val store = store(directory)
        val clip = store.adoptVideoClip(clipIn(directory))!!
        val draft = FeedbackDuckDraft(report = report(videoClip = clip), createdAtMillis = 5L)
        store.save(draft)

        assertTrue(store.clearDraft(draft.report.reportId))

        assertFalse(clip.file.exists())
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun discardDeletesTheSidecar() {
        val directory = tempDirectory()
        val store = store(directory)
        val clip = store.adoptVideoClip(clipIn(directory))!!
        store.save(FeedbackDuckDraft(report = report(videoClip = clip), createdAtMillis = 5L))

        assertTrue(store.discardDraft())

        assertFalse(clip.file.exists())
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun savingANewClipDeletesTheReplacedOne() {
        val directory = tempDirectory()
        val store = store(directory)
        val first = store.adoptVideoClip(clipIn(directory, bytes = 16))!!
        store.save(FeedbackDuckDraft(report = report(videoClip = first), createdAtMillis = 5L))
        val second = store.adoptVideoClip(clipIn(directory, bytes = 24))!!
        store.save(FeedbackDuckDraft(report = report(videoClip = second), createdAtMillis = 6L))

        assertFalse(first.file.exists())
        assertTrue(second.file.exists())
        val loaded = store.load() as FeedbackDuckDraftLoad.Found
        assertEquals(second.file, loaded.draft.report.videoClip!!.file)
    }

    @Test
    fun videoNamesWithPathPartsAreRejected() {
        val directory = tempDirectory()
        val store = store(directory)
        assertNull(store.videoFile("../../state.mp4"))
        assertNull(store.videoFile("notes.txt"))
        assertNotNull(store.videoFile("feedback-duck-video-1.mp4"))
    }
}