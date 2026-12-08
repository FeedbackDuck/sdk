package com.eslamx.feedbackduck

import android.app.Activity
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import android.view.WindowManager
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.nio.file.Files
import java.time.Duration
import java.util.Random
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FeedbackDuckScreenshotTest {
    private lateinit var context: Context

    private val fixedDiagnostics = FeedbackDiagnostics(
        osVersion = "16",
        appVersion = "1.5.1",
        build = "15",
        locale = "en-US",
    )

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        File(context.noBackupFilesDir, "feedback-duck").deleteRecursively()
        FeedbackDuck.resetForTesting()
    }

    @After
    fun tearDown() {
        FeedbackDuck.resetForTesting()
    }

    @Test
    fun noisy1600x3200BitmapEncodesAtOrUnder460800BytesWithoutApp1Exif() {
        val width = 1600
        val height = 3200
        val pixels = IntArray(width * height)
        val random = Random(42L)
        for (i in pixels.indices) {
            val r = random.nextInt(256)
            val g = random.nextInt(256)
            val b = random.nextInt(256)
            pixels[i] = Color.rgb(r, g, b)
        }
        val noisy = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)

        val encoded = ScreenshotBitmapCodec.encodeJpeg(noisy)
        assertNotNull("Expected noisy 1600x3200 bitmap to fit within ladder", encoded)
        assertTrue(
            "Expected encoded JPEG <= 460800 bytes, got ${encoded!!.size}",
            encoded.size in 1..FeedbackLimits.MAX_SCREENSHOT_BYTES,
        )
        assertCleanJpeg(encoded)

        val decoded = BitmapFactory.decodeByteArray(encoded, 0, encoded.size)
        assertNotNull(decoded)
        assertTrue(maxOf(decoded.width, decoded.height) <= FeedbackLimits.CAPTURE_MAX_LONG_SIDE)
    }

    @Test
    fun hideMarkSnapsOutwardWithoutAntiAliasingAtBothLadderSizes() {
        // 1600 ladder step with fractional coordinates on a bright bitmap.
        val source1600 = Bitmap.createBitmap(800, 1600, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.WHITE)
        }
        val fracHide = ScreenshotMark.Hide(left = 100.7f, top = 200.3f, right = 250.2f, bottom = 350.8f)

        val burned = ScreenshotBitmapCodec.burnMarks(source1600, listOf(fracHide))
        // Snapped outward (floor 100, floor 200, ceil 251, ceil 351) + 2 px -> [98, 253) x [198, 353).
        assertEquals(Color.BLACK, burned.getPixel(98, 198))
        assertEquals(Color.BLACK, burned.getPixel(252, 352))
        assertEquals(Color.WHITE, burned.getPixel(97, 198))
        assertEquals(Color.WHITE, burned.getPixel(253, 352))

        val encoded1600 = ScreenshotBitmapCodec.burnAndEncode(source1600, listOf(fracHide))
        assertNotNull(encoded1600)
        assertCleanJpeg(encoded1600!!.jpegBytes)
        val decoded1600 = BitmapFactory.decodeByteArray(encoded1600.jpegBytes, 0, encoded1600.jpegBytes.size)
        assertEquals(1600, maxOf(decoded1600.width, decoded1600.height))
        assertHideRectPureBlack(decoded1600, left = 100, top = 200, right = 250, bottom = 350)

        // 1200 ladder step: force 1600 qualities to exceed maxBytes so codec re-renders at 1200 px.
        val width = 800
        val height = 1600
        val pixels = IntArray(width * height)
        val random = Random(7L)
        for (i in pixels.indices) {
            pixels[i] = Color.rgb(
                180 + random.nextInt(76),
                180 + random.nextInt(76),
                180 + random.nextInt(76),
            )
        }
        val noisy1600 = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
            .copy(Bitmap.Config.ARGB_8888, true)
        // Clear a uniform card region around the Hide rect (like a UI card containing private text).
        val canvas1600 = android.graphics.Canvas(noisy1600)
        val cardPaint = android.graphics.Paint().apply { color = Color.rgb(180, 180, 180) }
        canvas1600.drawRect(80f, 180f, 280f, 380f, cardPaint)

        val scaled1200 = Bitmap.createScaledBitmap(noisy1600, 600, 1200, true)
        val encodedAt1200_60 = java.io.ByteArrayOutputStream().also {
            scaled1200.compress(Bitmap.CompressFormat.JPEG, 60, it)
        }.toByteArray()
        val encodedAt1600_50 = java.io.ByteArrayOutputStream().also {
            noisy1600.compress(Bitmap.CompressFormat.JPEG, 50, it)
        }.toByteArray()
        assertTrue(encodedAt1200_60.size < encodedAt1600_50.size)
        val thresholdBytes = (encodedAt1200_60.size + encodedAt1600_50.size) / 2

        val encoded1200 = ScreenshotBitmapCodec.burnAndEncode(
            source = noisy1600,
            marks = listOf(fracHide),
            maxBytes = thresholdBytes,
        )
        assertNotNull("Expected 1200 px fallback step to succeed", encoded1200)
        assertCleanJpeg(encoded1200!!.jpegBytes)
        val decoded1200 = BitmapFactory.decodeByteArray(encoded1200.jpegBytes, 0, encoded1200.jpegBytes.size)
        assertEquals(1200, maxOf(decoded1200.width, decoded1200.height))
        val scale = 1200f / 1600f
        assertHideRectPureBlack(
            decoded1200,
            left = kotlin.math.floor((fracHide.left * scale).toDouble()).toInt(),
            top = kotlin.math.floor((fracHide.top * scale).toDouble()).toInt(),
            right = kotlin.math.ceil((fracHide.right * scale).toDouble()).toInt() - 1,
            bottom = kotlin.math.ceil((fracHide.bottom * scale).toDouble()).toInt() - 1,
        )
    }

    @Test
    fun encodeFailureReturnsNullAndKeepsEditorOpenWithMarksAndShowsError() = runBlocking {
        val sample = Bitmap.createBitmap(200, 400, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        // Even 1200 @ 0.40 cannot fit into 100 bytes -> encode failure returns null.
        assertNull(ScreenshotBitmapCodec.encodeJpeg(sample, maxBytes = 100))
        assertNull(ScreenshotBitmapCodec.burnAndEncode(sample, emptyList(), maxBytes = 100))

        val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-fail").toFile())
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            draftStore = store,
            client = FeedbackDuckClient(FeedbackTransport { FeedbackHttpResponse(201, "{}") }, endpoint = TEST_ENDPOINT),
            diagnosticsProvider = { fixedDiagnostics },
            scope = scope,
            defaultDispatcher = Dispatchers.Unconfined,
            initialCapture = sample,
            screenshotEncoder = { _, _ -> null },
        )

        val hide = ScreenshotMark.Hide(10f, 10f, 50f, 50f)
        model.onOpenEditor()
        model.onEditorToolSelected(EditorTool.HIDE)
        model.onEditorAddMark(hide)
        model.onEditorDone().join()

        assertEquals(FeedbackDuckScreen.Editor, model.uiState.value.screen)
        assertEquals(listOf(hide), model.uiState.value.editorMarks)
        assertEquals(FeedbackFormFieldError.SCREENSHOT_INVALID, model.uiState.value.editorError)
        assertFalse(model.uiState.value.isEncodingScreenshot)
        assertFalse(model.uiState.value.isScreenshotAttached)
        scope.cancel()
    }

    @Test
    fun editorDoneTurnsSwitchOnAndBackIsIgnoredWhileSaving() = runBlocking {
        val sample = Bitmap.createBitmap(200, 400, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-done").toFile())
        val encodeStarted = CompletableDeferred<Unit>()
        val encodeGate = CompletableDeferred<Unit>()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            draftStore = store,
            client = FeedbackDuckClient(FeedbackTransport { FeedbackHttpResponse(201, "{}") }, endpoint = TEST_ENDPOINT),
            diagnosticsProvider = { fixedDiagnostics },
            scope = scope,
            defaultDispatcher = Dispatchers.IO,
            initialCapture = sample,
            screenshotEncoder = { bitmap, marks ->
                encodeStarted.complete(Unit)
                runBlocking { encodeGate.await() }
                ScreenshotBitmapCodec.burnAndEncode(bitmap, marks)
            },
        )

        assertFalse(model.uiState.value.isScreenshotAttached)
        model.onOpenEditor()
        val mark = ScreenshotMark.Box(20f, 20f, 80f, 80f)
        model.onEditorAddMark(mark)

        val doneJob = model.onEditorDone()
        encodeStarted.await()
        assertTrue(model.uiState.value.isEncodingScreenshot)

        // Back while saving must be ignored.
        model.onEditorCancel()
        assertEquals(FeedbackDuckScreen.Editor, model.uiState.value.screen)
        assertEquals(listOf(mark), model.uiState.value.editorMarks)

        encodeGate.complete(Unit)
        doneJob.join()

        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertTrue(model.uiState.value.isScreenshotAttached)
        assertFalse(model.uiState.value.isEncodingScreenshot)
        scope.cancel()
    }

    @Test
    fun cleanJpegMarkerWalkerRejectsApp1App13ComAndTrailingBytes() {
        val sample = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.BLUE) }
        val clean = ScreenshotBitmapCodec.encodeJpeg(sample)!!
        assertCleanJpeg(clean)

        // Inject APP1, APP13, COM, and trailing bytes; verify stripper removes them and fails closed on corruption.
        val app1Segment = byteArrayOf(0xFF.toByte(), 0xE1.toByte(), 0x00, 0x04, 0x11, 0x22)
        val app13Segment = byteArrayOf(0xFF.toByte(), 0xED.toByte(), 0x00, 0x04, 0x33, 0x44)
        val comSegment = byteArrayOf(0xFF.toByte(), 0xFE.toByte(), 0x00, 0x04, 0x41, 0x42)
        val dirty = clean.copyOfRange(0, 2) +
            app1Segment +
            app13Segment +
            clean.copyOfRange(2, clean.size - 2) +
            comSegment +
            clean.copyOfRange(clean.size - 2, clean.size) +
            byteArrayOf(0x99.toByte())
        val stripped = ScreenshotBitmapCodec.stripJpegMetadata(dirty)
        assertNotNull(stripped)
        assertCleanJpeg(stripped!!)
        assertNull(ScreenshotBitmapCodec.stripJpegMetadata(byteArrayOf(0x00, 0x01, 0x02, 0x03)))
        assertNull(ScreenshotBitmapCodec.stripJpegMetadata(clean.copyOfRange(0, clean.size - 3)))

        // Inject trailing byte after EOI -> marker walker rejects.
        val withTrailing = clean + byteArrayOf(0x00)
        assertTrue(runCatching { assertCleanJpeg(withTrailing) }.isFailure)

        // Inject APP1 before SOS -> marker walker rejects.
        val withApp1 = clean.copyOfRange(0, 2) + app1Segment + clean.copyOfRange(2, clean.size)
        assertTrue(runCatching { assertCleanJpeg(withApp1) }.isFailure)

        // Inject COM before EOI -> marker walker rejects.
        val withCom = clean.copyOfRange(0, clean.size - 2) + comSegment + clean.copyOfRange(clean.size - 2, clean.size)
        assertTrue(runCatching { assertCleanJpeg(withCom) }.isFailure)
    }

    @Test
    fun jpegStripperAllowlistStripsExifGpsAndFailsClosedOnBadLengthAndUnknownMarkers() {
        fun segment(marker: Int, payload: ByteArray): ByteArray {
            val length = payload.size + 2
            return byteArrayOf(
                0xFF.toByte(),
                marker.toByte(),
                ((length shr 8) and 0xFF).toByte(),
                (length and 0xFF).toByte(),
            ) + payload
        }

        // Real Bitmap.compress output passes allowlist stripper.
        val sample = Bitmap.createBitmap(120, 120, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.MAGENTA) }
        val compressedOut = java.io.ByteArrayOutputStream()
        assertTrue(sample.compress(Bitmap.CompressFormat.JPEG, 75, compressedOut))
        val strippedReal = ScreenshotBitmapCodec.stripJpegMetadata(compressedOut.toByteArray())
        assertNotNull(strippedReal)
        assertCleanJpeg(strippedReal!!)

        // Crafted JPEG with real EXIF APP1 carrying a GPS IFD, plus APP13, COM, inter-scan APP2, and trailing bytes.
        val app0 = segment(0xE0, "JFIF\u0000\u0001\u0001\u0000\u0000\u0001\u0000\u0001\u0000\u0000".encodeToByteArray())
        val exifGpsPayload = byteArrayOf(
            0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // "Exif\0\0"
            0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // TIFF big-endian header, IFD0 @ 8
            0x00, 0x01, // 1 entry in IFD0
            0x88.toByte(), 0x25, 0x00, 0x04, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x1A, // GPSInfo IFD pointer @ 26
            0x00, 0x00, 0x00, 0x00, // next IFD = 0
            0x00, 0x02, // 2 entries in GPS IFD
            0x00, 0x01, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x4E, 0x00, 0x00, 0x00, // GPSLatitudeRef = "N"
            0x00, 0x03, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x45, 0x00, 0x00, 0x00, // GPSLongitudeRef = "E"
            0x00, 0x00, 0x00, 0x00,
        )
        val app1ExifGps = segment(0xE1, exifGpsPayload)
        val app13 = segment(0xED, "Photoshop 3.0".encodeToByteArray())
        val com = segment(0xFE, "GPS_SECRET_COMMENT".encodeToByteArray())
        val dqt = segment(0xDB, byteArrayOf(0x00, 0x01, 0x02, 0x03))
        val sof0 = segment(0xC0, byteArrayOf(0x08, 0x00, 0x10, 0x00, 0x10, 0x01, 0x01, 0x11, 0x00))
        val dht = segment(0xC4, byteArrayOf(0x00, 0x01))
        val dri = segment(0xDD, byteArrayOf(0x00, 0x04))
        val sos = segment(0xDA, byteArrayOf(0x01, 0x01, 0x00, 0x00, 0x3F, 0x00))
        val scanData = byteArrayOf(0x11, 0xFF.toByte(), 0x00, 0x22, 0xFF.toByte(), 0xD0.toByte(), 0x33)
        val interScanApp2 = segment(0xE2, "ICC_PROFILE".encodeToByteArray())

        val crafted = byteArrayOf(0xFF.toByte(), 0xD8.toByte()) +
            app0 + app1ExifGps + app13 + com + dqt + sof0 + dht + dri +
            sos + scanData +
            interScanApp2 + com +
            sos + byteArrayOf(0x44, 0x55) +
            byteArrayOf(0xFF.toByte(), 0xD9.toByte()) +
            "TRAILING_SECRET".encodeToByteArray()

        val strippedCrafted = ScreenshotBitmapCodec.stripJpegMetadata(crafted)
        assertNotNull(strippedCrafted)
        assertCleanJpeg(strippedCrafted!!)
        val expected = byteArrayOf(0xFF.toByte(), 0xD8.toByte()) +
            app0 + dqt + sof0 + dht + dri +
            sos + scanData + sos + byteArrayOf(0x44, 0x55) +
            byteArrayOf(0xFF.toByte(), 0xD9.toByte())
        assertTrue(expected.contentEquals(strippedCrafted))

        // Bad segment lengths fail closed.
        val badLengthZero = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE1.toByte(), 0x00, 0x01, 0xFF.toByte(), 0xD9.toByte())
        assertNull(ScreenshotBitmapCodec.stripJpegMetadata(badLengthZero))
        val badLengthTruncated = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xDB.toByte(), 0x00, 0x20, 0x01, 0x02)
        assertNull(ScreenshotBitmapCodec.stripJpegMetadata(badLengthTruncated))

        // Unknown / non-allowlisted markers fail closed (0xF0, 0xCC, 0xC8, 0x01, RST0 outside scan).
        for (disallowed in listOf(0xF0, 0xCC, 0xC8)) {
            val withDisallowed = byteArrayOf(0xFF.toByte(), 0xD8.toByte()) +
                segment(disallowed, byteArrayOf(0x01, 0x02)) +
                byteArrayOf(0xFF.toByte(), 0xD9.toByte())
            assertNull(
                "Expected marker 0x${disallowed.toString(16)} to fail closed",
                ScreenshotBitmapCodec.stripJpegMetadata(withDisallowed),
            )
        }
        assertNull(
            ScreenshotBitmapCodec.stripJpegMetadata(
                byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0x01, 0xFF.toByte(), 0xD9.toByte()),
            ),
        )
        assertNull(
            ScreenshotBitmapCodec.stripJpegMetadata(
                byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xD0.toByte(), 0xFF.toByte(), 0xD9.toByte()),
            ),
        )
    }

    @Test
    fun hideMarkMakesPixelsBlackInOutputAndLeavesSurroundingPixelsIntact() {
        val source = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.WHITE)
        }
        val hide = ScreenshotMark.Hide(left = 80f, top = 160f, right = 240f, bottom = 300f)

        val burned = ScreenshotBitmapCodec.burnMarks(source, listOf(hide))
        assertEquals(Color.BLACK, burned.getPixel(160, 230))
        assertEquals(Color.WHITE, burned.getPixel(10, 10))

        val encoded = ScreenshotBitmapCodec.burnAndEncode(source, listOf(hide))!!
        assertCleanJpeg(encoded.jpegBytes)

        val decoded = BitmapFactory.decodeByteArray(encoded.jpegBytes, 0, encoded.jpegBytes.size)
        assertNotNull(decoded)
        val hiddenPixel = decoded.getPixel(160, 230)
        assertTrue(Color.red(hiddenPixel) <= 8)
        assertTrue(Color.green(hiddenPixel) <= 8)
        assertTrue(Color.blue(hiddenPixel) <= 8)

        val outsidePixel = decoded.getPixel(10, 10)
        assertTrue(Color.red(outsidePixel) >= 245)
        assertTrue(Color.green(outsidePixel) >= 245)
        assertTrue(Color.blue(outsidePixel) >= 245)
    }

    @Test
    fun penAndBoxDrawMarkColorAndEncodingRunsOffCallerThread() = runBlocking {
        val source = Bitmap.createBitmap(400, 800, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.WHITE)
        }
        val pen = ScreenshotMark.Pen(listOf(ImagePoint(20f, 20f), ImagePoint(100f, 20f)))
        val box = ScreenshotMark.Box(left = 50f, top = 100f, right = 150f, bottom = 200f)

        val burned = ScreenshotBitmapCodec.burnMarks(source, listOf(pen, box))
        assertEquals(ScreenshotMarks.MARK_COLOR_ARGB, burned.getPixel(60, 20))
        assertEquals(ScreenshotMarks.MARK_COLOR_ARGB, burned.getPixel(100, 100))

        val callerThread = Thread.currentThread().name
        var encodeThread: String? = null
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-thread").toFile())
        val runtimeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            draftStore = store,
            client = FeedbackDuckClient(FeedbackTransport { FeedbackHttpResponse(201, "{}") }, endpoint = TEST_ENDPOINT),
            diagnosticsProvider = { fixedDiagnostics },
            scope = runtimeScope,
            defaultDispatcher = Dispatchers.Default.let { base ->
                object : kotlinx.coroutines.CoroutineDispatcher() {
                    override fun dispatch(context: kotlin.coroutines.CoroutineContext, block: Runnable) {
                        base.dispatch(context) {
                            encodeThread = Thread.currentThread().name
                            block.run()
                        }
                    }
                }
            },
            initialCapture = source,
        )
        model.onOpenEditor()
        model.onEditorAddMark(pen)
        model.onEditorDone().join()
        assertNotNull(encodeThread)
        assertTrue(encodeThread != callerThread)
        runtimeScope.cancel()
    }

    @Test
    fun launchAutoRetryResendsStoredScreenshotFromV3Draft() = runBlocking {
        val store = FeedbackDuckDraftStore(File(context.noBackupFilesDir, "feedback-duck"))
        val dummyScreenshot = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        val report = store.newReport(
            appId = "test-app",
            type = FeedbackType.BUG,
            message = "Saved screenshot report",
            title = null,
            email = null,
            diagnostics = fixedDiagnostics,
            screenshotBytes = dummyScreenshot,
        )
        store.save(
            FeedbackDuckDraft(
                report = report,
                createdAtMillis = 100L,
                attemptCount = 1,
                lastResultRetryable = true,
            ),
        )

        val worker = FakeWorker(
            reportResponse = {
                FeedbackHttpResponse(201, "{\"reportId\":\"${report.reportId}\"}")
            },
        )
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "test-app", appName = "Test App"),
            transport = worker,
            ioDispatcher = Dispatchers.Unconfined,
        ).join()

        // The media goes straight to storage with the exact bytes, and the report names its ID.
        val screenshotPut = worker.putRequestsFor("screenshot").single()
        assertTrue(dummyScreenshot.contentEquals(screenshotPut.body))
        val reportJson = worker.lastReportJson()
        assertFalse(reportJson.has("screenshot"))
        assertEquals(
            worker.issuedIds.first().getValue("screenshot"),
            reportJson.getJSONObject("media").getString("screenshot"),
        )
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
    }

    @Test
    fun smallRectMarksAreDroppedAndStrokeWidthRespectsMinimumAndRatio() {
        assertNull(
            ScreenshotMarks.buildRectMark(
                tool = EditorTool.BOX,
                start = ImagePoint(10f, 10f),
                end = ImagePoint(17.5f, 40f),
                imageWidth = 400,
                imageHeight = 800,
            ),
        )
        assertNull(
            ScreenshotMarks.buildRectMark(
                tool = EditorTool.HIDE,
                start = ImagePoint(10f, 10f),
                end = ImagePoint(40f, 17.9f),
                imageWidth = 400,
                imageHeight = 800,
            ),
        )
        val valid = ScreenshotMarks.buildRectMark(
            tool = EditorTool.HIDE,
            start = ImagePoint(20f, 20f),
            end = ImagePoint(10f, 12f),
            imageWidth = 400,
            imageHeight = 800,
        )
        assertEquals(ScreenshotMark.Hide(10f, 12f, 20f, 20f), valid)

        assertEquals(3f, ScreenshotMarks.strokeWidthPx(200, 400), 0.001f)
        assertEquals(9.6f, ScreenshotMarks.strokeWidthPx(800, 1600), 0.001f)
    }

    @Test
    fun captureDisabledWhenConfigFalseOrPublicRepoOrFlagSecureWithLaidOutDecorViewAndDroppedOnClose() = runBlocking {
        val sample = Bitmap.createBitmap(200, 400, Bitmap.Config.ARGB_8888)
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-cfg").toFile())
        val client = FeedbackDuckClient(FeedbackTransport { FeedbackHttpResponse(201, "{}") }, endpoint = TEST_ENDPOINT)

        val disabledModel = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "a",
                appName = "A",
                fields = FeedbackDuckFields(screenshot = FeedbackDuckFieldMode.Off),
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            initialCapture = sample,
        )
        assertFalse(disabledModel.uiState.value.hasScreenshotCapture)

        val publicModel = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "a",
                appName = "A",
                publicRepo = FeedbackDuckPublicRepo("a/b"),
            ),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            initialCapture = sample,
        )
        assertFalse(publicModel.uiState.value.hasScreenshotCapture)

        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var pixelCopyCalls = 0
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            pixelCopyCalls += 1
            destBitmap.eraseColor(Color.GREEN)
            onResult(PixelCopy.SUCCESS)
        }

        // Laid-out decor view WITHOUT FLAG_SECURE captures non-null screenshot.
        val openActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        FeedbackDuck.present(openActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, pixelCopyCalls)
        assertNotNull(FeedbackDuck.currentCaptureForTesting())

        // Closing the presented UI drops any in-memory capture.
        FeedbackDuck.markPresented(true)
        assertNotNull(FeedbackDuck.currentCaptureForTesting())
        FeedbackDuck.markPresented(false)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        // Laid-out decor view WITH FLAG_SECURE skips PixelCopy and leaves capture null.
        val secureActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = true)
        FeedbackDuck.present(secureActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, pixelCopyCalls)
        assertNull(FeedbackDuck.currentCaptureForTesting())
    }

    @Test
    fun captureTimeoutAndLateCallbackPast3000msCapAndOverBudgetDropsAndRawBitmapRecycles() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        // 1. Timeout at 500ms launches without capture; callback past 3000ms drops and recycles rawBitmap.
        var capturedBitmap: Bitmap? = null
        var lateCallback: ((Int) -> Unit)? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            capturedBitmap = destBitmap
            lateCallback = onResult
        }
        val activity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNotNull(lateCallback)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        // Advance past 500ms budget -> timeout fires and launches FeedbackDuckActivity with null capture.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(501))
        assertNull(FeedbackDuck.currentCaptureForTesting())
        assertNotNull(Shadows.shadowOf(activity).nextStartedActivity)

        // Advance past 3000ms hard cap -> late PixelCopy callback is dropped and rawBitmap recycled.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(2500))
        lateCallback!!.invoke(PixelCopy.SUCCESS)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(FeedbackDuck.currentCaptureForTesting())
        assertTrue(capturedBitmap!!.isRecycled)

        // Reset presentation state for next capture check.
        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)

        // 2. Elapsed > 3000ms hard cap measured via clock even when PixelCopy succeeds synchronously drops the image.
        var fakeNanos = 1_000_000_000L
        FeedbackDuck.nanoClock = { fakeNanos }
        var syncOverCapBitmap: Bitmap? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            syncOverCapBitmap = destBitmap
            fakeNanos += 3_001_000_000L
            onResult(PixelCopy.SUCCESS)
        }
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(FeedbackDuck.currentCaptureForTesting())
        assertTrue(syncOverCapBitmap!!.isRecycled)
        assertNotNull(Shadows.shadowOf(activity).nextStartedActivity)
        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)

        // 3. Full-window bitmap larger than 1600px is recycled after scaling when scaled !== rawBitmap.
        FeedbackDuck.nanoClock = { 2_000_000_000L }
        var largeRawBitmap: Bitmap? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            largeRawBitmap = destBitmap
            destBitmap.eraseColor(Color.RED)
            onResult(PixelCopy.SUCCESS)
        }
        val largeActivity = buildLaidOutHostActivity(width = 1800, height = 3600, secure = false)
        FeedbackDuck.present(largeActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        val scaled = FeedbackDuck.currentCaptureForTesting()
        assertNotNull(scaled)
        assertEquals(800, scaled!!.width)
        assertEquals(1600, scaled.height)
        assertTrue(largeRawBitmap!!.isRecycled)
        assertFalse(scaled.isRecycled)
    }

    @Test
    fun bubbleHideConfirmationWaitsWhenBubbleShownAndPresentGuardPreventsReentryUntilOnStart() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var pixelCopyCalls = 0
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            pixelCopyCalls += 1
            destBitmap.eraseColor(Color.CYAN)
            onResult(PixelCopy.SUCCESS)
        }

        val activity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)

        // When bubble is visible in host, present() waits for captureSignal before PixelCopy.
        FeedbackDuck.setHostBubbleVisible(true)
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuck.isCapturing.value)
        assertEquals(0, pixelCopyCalls)

        // Second trigger during capture window does nothing.
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(0, pixelCopyCalls)

        // Confirm two frames hidden -> PixelCopy runs and Activity launches once.
        FeedbackDuck.captureSignal.value!!.complete(Unit)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, pixelCopyCalls)
        assertNotNull(FeedbackDuck.currentCaptureForTesting())
        assertNotNull(Shadows.shadowOf(activity).nextStartedActivity)

        // Second trigger after capture finished but before Activity.onStart() does nothing.
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, pixelCopyCalls)
        assertNull(Shadows.shadowOf(activity).nextStartedActivity)

        // Once Activity.onStart() runs (markPresented(true)) and then finishes, present() works again.
        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)

        // When no bubble is shown, capture proceeds immediately without waiting for any signal.
        FeedbackDuck.setHostBubbleVisible(false)
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(2, pixelCopyCalls)
        assertNull(FeedbackDuck.captureSignal.value)
        assertNotNull(FeedbackDuck.currentCaptureForTesting())
        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)

        // Launch failure resets presenting flag so a later present() succeeds.
        val failingContext = object : ContextWrapper(context) {
            override fun startActivity(intent: Intent) {
                throw ActivityNotFoundException("cannot launch")
            }
        }
        FeedbackDuck.present(failingContext)
        FeedbackDuck.present(activity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(3, pixelCopyCalls)
    }

    @Test
    fun editorMarksPersistAcrossToggleAndCancelDiscardsVisitWhileRetryResendsScreenshot() = runBlocking {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-flow").toFile())
        var reportAttempt = 0
        var clearedRuntimeCapture = false
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        val worker = FakeWorker(
            reportResponse = { request ->
                reportAttempt += 1
                val reportId = reportJsonObject(request).getString("reportId")
                when (reportAttempt) {
                    1 -> FeedbackHttpResponse(500, "")
                    2 -> FeedbackHttpResponse(400, "{\"error\":\"invalid:screenshot\"}")
                    else -> FeedbackHttpResponse(201, "{\"reportId\":\"$reportId\"}")
                }
            },
        )
        val client = FeedbackDuckClient(worker, endpoint = TEST_ENDPOINT)
        val capture = Bitmap.createBitmap(200, 400, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.WHITE)
        }
        val model = FeedbackDuckFormModel(
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            draftStore = store,
            client = client,
            diagnosticsProvider = { fixedDiagnostics },
            scope = scope,
            defaultDispatcher = Dispatchers.Unconfined,
            onClearCapture = { clearedRuntimeCapture = true },
            initialCapture = capture,
        )

        // Switch starts OFF by default.
        assertTrue(model.uiState.value.hasScreenshotCapture)
        assertFalse(model.uiState.value.isScreenshotAttached)

        // Turn switch ON, open editor, draw Hide mark, tap Done.
        model.onScreenshotToggled(true)
        assertTrue(model.uiState.value.isScreenshotAttached)
        model.onOpenEditor()
        assertEquals(FeedbackDuckScreen.Editor, model.uiState.value.screen)
        assertEquals(EditorTool.PEN, model.uiState.value.editorTool)

        val hide = ScreenshotMark.Hide(10f, 10f, 60f, 60f)
        val box = ScreenshotMark.Box(70f, 70f, 120f, 120f)
        model.onEditorToolSelected(EditorTool.HIDE)
        model.onEditorAddMark(hide)
        model.onEditorToolSelected(EditorTool.BOX)
        model.onEditorAddMark(box)
        model.onEditorUndo()
        assertEquals(listOf(hide), model.uiState.value.editorMarks)
        model.onEditorDone().join()

        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)

        // Second editor visit starts with prior committed marks; Cancel discards visit changes.
        model.onOpenEditor()
        assertEquals(listOf(hide), model.uiState.value.editorMarks)
        model.onEditorAddMark(box)
        model.onEditorCancel()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)

        // Toggling OFF and ON preserves committed marks while form is open.
        model.onScreenshotToggled(false)
        assertFalse(model.uiState.value.isScreenshotAttached)
        model.onScreenshotToggled(true)
        assertTrue(model.uiState.value.isScreenshotAttached)

        model.onMessageChanged("Bug with redaction")
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
        assertNotNull(model.uiState.value.preview?.screenshotBitmap)

        // Attempt 1: 500 -> Retry; runtime capture cleared, draft keeps screenshot.
        model.onSendTapped().join()
        assertTrue(clearedRuntimeCapture)
        assertEquals(FeedbackDuckResult.Retry(null), model.uiState.value.result)
        val storedDraft = (store.load() as FeedbackDuckDraftLoad.Found).draft
        assertNotNull(storedDraft.report.screenshotBytes)
        assertEquals(1, worker.uploadsCalls)
        assertEquals(1, worker.putCalls)

        // Attempt 2: Send now reuses the uploaded ID -> 400 invalid:screenshot, no second upload.
        model.onSendWaitingDraftTapped().join()
        assertEquals(FeedbackDuckResult.Rejected(400, "screenshot"), model.uiState.value.result)
        assertEquals(1, worker.uploadsCalls)
        assertEquals(1, worker.putCalls)
        val screenshotPut = worker.putRequestsFor("screenshot").single()
        assertTrue(storedDraft.report.screenshotBytes!!.contentEquals(screenshotPut.body))
        assertEquals(
            worker.issuedIds.first().getValue("screenshot"),
            worker.lastReportJson().getJSONObject("media").getString("screenshot"),
        )

        // Edit after rejected(screenshot): row stays, switch ON, Mark up decodes sent JPEG with empty marks.
        model.onEditFromResult()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertEquals(FeedbackFormFieldError.SCREENSHOT_INVALID, model.uiState.value.screenshotError)
        assertTrue(model.uiState.value.hasScreenshotCapture)
        assertTrue(model.uiState.value.isScreenshotAttached)
        assertTrue(model.uiState.value.canMarkupScreenshot)

        model.onOpenEditor()
        assertEquals(FeedbackDuckScreen.Editor, model.uiState.value.screen)
        assertNotNull(model.uiState.value.editorSourceBitmap)
        assertTrue(model.uiState.value.editorMarks.isEmpty())

        val postEditPen = ScreenshotMark.Pen(listOf(ImagePoint(30f, 30f), ImagePoint(90f, 90f)))
        model.onEditorAddMark(postEditPen)
        model.onEditorDone().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)
        assertTrue(model.uiState.value.isScreenshotAttached)
        assertNull(model.uiState.value.screenshotError)

        // Toggling OFF removes the row since no original capture remains.
        model.onScreenshotToggled(false)
        assertFalse(model.uiState.value.hasScreenshotCapture)
        assertFalse(model.uiState.value.isScreenshotAttached)
        assertFalse(model.uiState.value.canMarkupScreenshot)
        assertNull(model.uiState.value.screenshotThumbnail)
        assertNull(model.uiState.value.screenshotError)

        model.onPreviewTapped().join()
        assertNull(model.uiState.value.preview?.screenshotBitmap)
        model.onSendTapped().join()
        assertTrue(model.uiState.value.result is FeedbackDuckResult.Delivered)
        assertFalse(worker.lastReportJson().has("media"))
        assertEquals(1, worker.uploadsCalls)
        assertEquals(FeedbackDuckDraftLoad.Missing, store.load())
        scope.cancel()
    }

    @Test
    fun droppedStartActivityWatchdogAndCatchAndLateOnStartAndReconfigureWorkCleanly() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            destBitmap.eraseColor(Color.GREEN)
            onResult(PixelCopy.SUCCESS)
        }

        // 1. Context whose startActivity does nothing (simulates API 29+ background drop):
        // 2s watchdog resets presenting flag and recycles + clears capturedScreenshot.
        val hostActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        var silentStarts = 0
        val silentContext = object : ContextWrapper(hostActivity) {
            override fun startActivity(intent: Intent) {
                silentStarts += 1
            }
        }
        FeedbackDuck.present(silentContext)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(1, silentStarts)
        val droppedCapture = FeedbackDuck.currentCaptureForTesting()
        assertNotNull(droppedCapture)
        assertFalse(droppedCapture!!.isRecycled)

        // Second present() is blocked while awaiting launch within 2s.
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(Shadows.shadowOf(hostActivity).nextStartedActivity)

        // Advance main looper 2s -> watchdog triggers, recycles capture, and unblocks present().
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(2))
        assertNull(FeedbackDuck.currentCaptureForTesting())
        assertTrue(droppedCapture.isRecycled)

        // New present() works after watchdog fires.
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        val launchedIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        assertNotNull(launchedIntent)
        val secondToken = launchedIntent!!.getLongExtra(FeedbackDuck.EXTRA_LAUNCH_TOKEN, FeedbackDuck.NO_LAUNCH_TOKEN)
        assertTrue(secondToken != FeedbackDuck.NO_LAUNCH_TOKEN)

        // Late onStart with an older launch token must not clear or confuse the active launch.
        FeedbackDuck.markPresented(true, secondToken - 1L)
        assertFalse(FeedbackDuck.state.value.isPresented)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(Shadows.shadowOf(hostActivity).nextStartedActivity)

        // Real onStart for the active launch presents and clears on destroy.
        FeedbackDuck.markPresented(true, secondToken)
        assertTrue(FeedbackDuck.state.value.isPresented)
        FeedbackDuck.markPresented(false, secondToken)
        assertFalse(FeedbackDuck.state.value.isPresented)

        // 2. Throwing startActivity catch block recycles capturedScreenshot and resets presenting flag.
        val throwingContext = object : ContextWrapper(hostActivity) {
            override fun startActivity(intent: Intent) {
                throw SecurityException("denied")
            }
        }
        FeedbackDuck.present(throwingContext)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(FeedbackDuck.currentCaptureForTesting())
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        val afterCatchIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        assertNotNull(afterCatchIntent)
        FeedbackDuck.markPresented(
            true,
            afterCatchIntent!!.getLongExtra(FeedbackDuck.EXTRA_LAUNCH_TOKEN, FeedbackDuck.NO_LAUNCH_TOKEN),
        )
        FeedbackDuck.markPresented(false)

        // 3. Stale finishCapture after configureInternal() must not clear the new presentation's flag.
        FeedbackDuck.setHostBubbleVisible(true)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuck.isCapturing.value)

        // Advance 300ms (capture #1 timeout is at 500ms), reconfigure, then start #2 (timeout at 800ms).
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(300))
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()
        FeedbackDuck.setHostBubbleVisible(true)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(FeedbackDuck.isCapturing.value)
        val secondSignal = FeedbackDuck.captureSignal.value
        assertNotNull(secondSignal)

        // Advance 250ms (t=550ms): capture #1 timeout fires, capture #2 (t=800ms) must remain active.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(250))
        assertTrue(FeedbackDuck.isCapturing.value)
        assertTrue(FeedbackDuck.captureSignal.value === secondSignal)
        // Duplicate present() during #2 must still be blocked (stale #1 did not reset isPresenting).
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNull(Shadows.shadowOf(hostActivity).nextStartedActivity)

        // Now complete #2 and verify presentation #2 launches once.
        secondSignal!!.complete(Unit)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNotNull(Shadows.shadowOf(hostActivity).nextStartedActivity)
        FeedbackDuck.markPresented(true)
        FeedbackDuck.markPresented(false)
    }

    @Test
    fun editBaseBitmapRecyclesOnCloseAndSourceChangeWithoutRecyclingUiBitmapsAndMidCopyCancelRecyclesRawBitmap() =
        runBlocking {
            val store = FeedbackDuckDraftStore(Files.createTempDirectory("fb-shot-recycle").toFile())
            val client = FeedbackDuckClient(
                FeedbackTransport { FeedbackHttpResponse(500, "") },
                endpoint = TEST_ENDPOINT,
            )
            val capture = Bitmap.createBitmap(120, 240, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
            val model = FeedbackDuckFormModel(
                config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
                draftStore = store,
                client = client,
                diagnosticsProvider = { fixedDiagnostics },
                scope = scope,
                defaultDispatcher = Dispatchers.Unconfined,
                initialCapture = capture,
            )

            // Fail send so originalCapture is cleared and Edit restores attached JPEG.
            model.onMessageChanged("Check edit base recycle")
            model.onScreenshotToggled(true)
            model.onPreviewTapped().join()
            model.onSendTapped().join()
            model.onEditFromResult()

            // Open editor -> editBaseBitmap is created; cancel editor -> editBaseBitmap recycled, thumbnail intact.
            model.onOpenEditor()
            val firstEditBase = model.uiState.value.editorSourceBitmap
            assertNotNull(firstEditBase)
            val thumbnail = model.uiState.value.screenshotThumbnail
            assertNotNull(thumbnail)
            assertFalse(firstEditBase!!.isRecycled)

            model.onEditorCancel()
            assertNull(model.uiState.value.editorSourceBitmap)
            assertTrue(firstEditBase.isRecycled)
            assertFalse(thumbnail!!.isRecycled)

            // Open editor again, add a mark, tap Done -> second editBaseBitmap recycled, new thumbnail intact.
            model.onOpenEditor()
            val secondEditBase = model.uiState.value.editorSourceBitmap
            assertNotNull(secondEditBase)
            assertTrue(secondEditBase !== firstEditBase)
            assertFalse(secondEditBase!!.isRecycled)

            model.onEditorAddMark(ScreenshotMark.Box(10f, 10f, 50f, 50f))
            model.onEditorDone().join()
            assertNull(model.uiState.value.editorSourceBitmap)
            assertTrue(secondEditBase.isRecycled)
            val updatedThumb = model.uiState.value.screenshotThumbnail
            assertNotNull(updatedThumb)
            assertFalse(updatedThumb!!.isRecycled)
            scope.cancel()

            // Cancelling runtime scope mid-copy recycles rawBitmap.
            FeedbackDuck.configureInternal(
                context = context,
                config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
                transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                ioDispatcher = Dispatchers.Unconfined,
                defaultDispatcher = Dispatchers.Default,
            ).join()
            var rawCaptured: Bitmap? = null
            FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
                rawCaptured = destBitmap
                destBitmap.eraseColor(Color.YELLOW)
                onResult(PixelCopy.SUCCESS)
                // Cancel the runtime scope before defaultDispatcher scale coroutine completes.
                FeedbackDuck.configureInternal(
                    context = context,
                    config = FeedbackDuckConfig(
                endpoint = TEST_ENDPOINT,
                appId = "a",
                appName = "A",
                fields = FeedbackDuckFields(screenshot = FeedbackDuckFieldMode.Off),
            ),
                    transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
                    ioDispatcher = Dispatchers.Unconfined,
                    defaultDispatcher = Dispatchers.Unconfined,
                )
            }
            val hostActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
            FeedbackDuck.present(hostActivity)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(100)
            Shadows.shadowOf(Looper.getMainLooper()).idle()
            assertNotNull(rawCaptured)
            assertTrue(rawCaptured!!.isRecycled)
        }

    @Test
    fun lateCallbackAt700msAttachesToOpenFormWithRowVisibleAndSwitchOff() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var rawBitmap: Bitmap? = null
        var lateCallback: ((Int) -> Unit)? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            rawBitmap = destBitmap
            destBitmap.eraseColor(Color.CYAN)
            lateCallback = onResult
        }

        val hostActivity = buildLaidOutHostActivity(width = 1800, height = 3600, secure = false)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNotNull(lateCallback)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        // At 500ms the form launches without a capture.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val startedIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        assertNotNull(startedIntent)
        assertNull(FeedbackDuck.currentCaptureForTesting())
        // The started PixelCopy keeps the bubble hidden until it delivers (9.12.2).
        assertTrue(FeedbackDuck.isCapturing.value)

        val formController = Robolectric.buildActivity(FeedbackDuckActivity::class.java, startedIntent)
            .create()
            .start()
        val formModel = FeedbackDuck.obtainFormModel()!!
        val observedStates = mutableListOf<FeedbackDuckUiState>()
        val collectJob = launch(Dispatchers.Unconfined) {
            formModel.uiState.toList(observedStates)
        }

        formModel.onTitleChanged("Loaded device bug")
        formModel.onMessageChanged("Screenshot took 700 ms")
        assertFalse(formModel.uiState.value.hasScreenshotCapture)
        assertFalse(formModel.uiState.value.isScreenshotAttached)

        // At 700ms the in-flight PixelCopy callback completes and attaches to the open form.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(200))
        lateCallback!!.invoke(PixelCopy.SUCCESS)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        val finalState = formModel.uiState.value
        assertFalse(FeedbackDuck.isCapturing.value)
        assertTrue(finalState.hasScreenshotCapture)
        assertFalse(finalState.isScreenshotAttached)
        assertTrue(finalState.canMarkupScreenshot)
        assertNotNull(finalState.screenshotThumbnail)
        assertEquals(800, finalState.screenshotThumbnail!!.width)
        assertEquals(1600, finalState.screenshotThumbnail!!.height)
        assertFalse(finalState.screenshotThumbnail!!.isRecycled)
        assertTrue(rawBitmap!!.isRecycled)
        assertEquals("Loaded device bug", finalState.title)
        assertEquals("Screenshot took 700 ms", finalState.message)
        assertTrue(observedStates.any { !it.hasScreenshotCapture })
        assertTrue(observedStates.last().hasScreenshotCapture)
        assertNotNull(FeedbackDuck.currentCaptureForTesting())

        collectJob.cancel()
        formController.get().finish()
        formController.stop().destroy()
        Unit
    }

    @Test
    fun lateCallbackAt3100msIsDroppedAndRecycledNeverAttached() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var rawBitmap: Bitmap? = null
        var lateCallback: ((Int) -> Unit)? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            rawBitmap = destBitmap
            destBitmap.eraseColor(Color.GREEN)
            lateCallback = onResult
        }

        val hostActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNotNull(lateCallback)

        // Form opens at 500ms without capture.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val startedIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        assertNotNull(startedIntent)
        val formController = Robolectric.buildActivity(FeedbackDuckActivity::class.java, startedIntent)
            .create()
            .start()
        val formModel = FeedbackDuck.obtainFormModel()!!
        assertFalse(formModel.uiState.value.hasScreenshotCapture)

        // Advance to 3100ms total -> past 3000ms hard cap.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(2600))
        lateCallback!!.invoke(PixelCopy.SUCCESS)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertTrue(rawBitmap!!.isRecycled)
        assertFalse(formModel.uiState.value.hasScreenshotCapture)
        assertFalse(formModel.uiState.value.isScreenshotAttached)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        formController.get().finish()
        formController.stop().destroy()
        Unit
    }

    @Test
    fun formClosedBeforeLateCallbackRecyclesAndNeverAttaches() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var firstRawBitmap: Bitmap? = null
        var firstLateCallback: ((Int) -> Unit)? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            firstRawBitmap = destBitmap
            destBitmap.eraseColor(Color.MAGENTA)
            firstLateCallback = onResult
        }

        val hostActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertNotNull(firstLateCallback)

        // Form opens at 500ms with no capture.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val firstIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        assertNotNull(firstIntent)
        val firstController = Robolectric.buildActivity(FeedbackDuckActivity::class.java, firstIntent)
            .create()
            .start()
        val firstModel = FeedbackDuck.obtainFormModel()!!

        // User closes form at 600ms before the late callback arrives.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
        firstController.get().finish()
        firstController.stop().destroy()
        assertFalse(FeedbackDuck.state.value.isPresented)

        // Late callback arrives at 700ms -> recycled and never attached.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
        firstLateCallback!!.invoke(PixelCopy.SUCCESS)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertTrue(firstRawBitmap!!.isRecycled)
        // The form closed first, so the late delivery must still show the bubble again.
        assertFalse(FeedbackDuck.isCapturing.value)
        assertFalse(firstModel.uiState.value.hasScreenshotCapture)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        // Launch token change guard: close form #2, open form #3, then stale #2 callback drops & recycles.
        var staleBitmap: Bitmap? = null
        var staleCallback: ((Int) -> Unit)? = null
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            staleBitmap = destBitmap
            staleCallback = onResult
        }
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val secondIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        val secondController = Robolectric.buildActivity(FeedbackDuckActivity::class.java, secondIntent)
            .create()
            .start()
        secondController.get().finish()
        secondController.stop().destroy()

        // Open form #3 with a pending PixelCopy (no capture yet).
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, _, _, _ -> }
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        val thirdIntent = Shadows.shadowOf(hostActivity).nextStartedActivity
        val thirdController = Robolectric.buildActivity(FeedbackDuckActivity::class.java, thirdIntent)
            .create()
            .start()
        val thirdModel = FeedbackDuck.obtainFormModel()!!

        // Stale callback from #2 arrives while #3 is open -> dropped, recycled, and #3 stays clean.
        staleCallback!!.invoke(PixelCopy.SUCCESS)
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertTrue(staleBitmap!!.isRecycled)
        assertFalse(thirdModel.uiState.value.hasScreenshotCapture)
        assertNull(FeedbackDuck.currentCaptureForTesting())

        thirdController.get().finish()
        thirdController.stop().destroy()
        Unit
    }

    @Test
    fun frameWaitStillPendingAt500msNeverRequestsPixelCopy() = runBlocking {
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(endpoint = TEST_ENDPOINT, appId = "a", appName = "A"),
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
        ).join()

        var frameWaitReady: (() -> Unit)? = null
        FeedbackDuck.captureFrameWaiter = CaptureFrameWaiter { _, onReady ->
            frameWaitReady = onReady
        }
        var pixelCopyCalls = 0
        FeedbackDuck.pixelCopyRequester = WindowPixelCopyRequester { _, destBitmap, _, onResult ->
            pixelCopyCalls += 1
            destBitmap.eraseColor(Color.BLUE)
            onResult(PixelCopy.SUCCESS)
        }

        FeedbackDuck.setHostBubbleVisible(true)
        val hostActivity = buildLaidOutHostActivity(width = 400, height = 800, secure = false)
        FeedbackDuck.present(hostActivity)
        Shadows.shadowOf(Looper.getMainLooper()).idle()

        assertNotNull(frameWaitReady)
        assertTrue(FeedbackDuck.isCapturing.value)
        assertEquals(0, pixelCopyCalls)

        // Advance to 500ms while frame wait is still pending -> form opens without capture.
        Shadows.shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(500))
        assertNotNull(Shadows.shadowOf(hostActivity).nextStartedActivity)
        assertFalse(FeedbackDuck.isCapturing.value)
        assertEquals(0, pixelCopyCalls)

        // Even if the frame waiter fires after 500ms, PixelCopy must never be requested.
        frameWaitReady!!.invoke()
        Shadows.shadowOf(Looper.getMainLooper()).idle()
        assertEquals(0, pixelCopyCalls)
        assertNull(FeedbackDuck.currentCaptureForTesting())
    }

    private fun buildLaidOutHostActivity(
        width: Int,
        height: Int,
        secure: Boolean,
    ): Activity {
        val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
        if (secure) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        val decor = activity.window.decorView
        decor.measure(
            View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY),
        )
        decor.layout(0, 0, width, height)
        assertEquals(width, decor.width)
        assertEquals(height, decor.height)
        assertTrue(decor.isAttachedToWindow)
        return activity
    }

    private fun assertHideRectPureBlack(
        decoded: Bitmap,
        left: Int,
        top: Int,
        right: Int,
        bottom: Int,
    ) {
        val edgePoints = listOf(
            left to top,
            right to top,
            left to bottom,
            right to bottom,
            (left + right) / 2 to top,
            (left + right) / 2 to bottom,
            left to (top + bottom) / 2,
            right to (top + bottom) / 2,
        )
        for ((x, y) in edgePoints) {
            val pixel = decoded.getPixel(x, y)
            assertTrue("Expected R<=8 at ($x,$y), was ${Color.red(pixel)}", Color.red(pixel) <= 8)
            assertTrue("Expected G<=8 at ($x,$y), was ${Color.green(pixel)}", Color.green(pixel) <= 8)
            assertTrue("Expected B<=8 at ($x,$y), was ${Color.blue(pixel)}", Color.blue(pixel) <= 8)
        }
    }

    private fun assertCleanJpeg(bytes: ByteArray) {
        assertTrue("Expected JPEG header", bytes.size >= 4)
        assertEquals(0xFF.toByte(), bytes[0])
        assertEquals(0xD8.toByte(), bytes[1])
        assertEquals(0xFF.toByte(), bytes[2])

        var index = 2
        var sawEoi = false
        while (index < bytes.size) {
            assertEquals("Expected marker prefix 0xFF at $index", 0xFF, bytes[index].toInt() and 0xFF)
            while (index < bytes.size && (bytes[index].toInt() and 0xFF) == 0xFF) {
                index += 1
            }
            assertTrue("Truncated marker at end of JPEG", index < bytes.size)
            val marker = bytes[index].toInt() and 0xFF
            index += 1

            if (marker == 0xD9) {
                sawEoi = true
                assertEquals("Unexpected trailing bytes after EOI", bytes.size, index)
                break
            }
            if (marker == 0x01 || marker in 0xD0..0xD7) {
                continue
            }
            assertFalse("Unexpected APP1-APP15 marker 0x${marker.toString(16)}", marker in 0xE1..0xEF)
            assertFalse("Unexpected COM marker 0xFE", marker == 0xFE)

            assertTrue("Missing segment length for marker 0x${marker.toString(16)}", index + 1 < bytes.size)
            val length = ((bytes[index].toInt() and 0xFF) shl 8) or (bytes[index + 1].toInt() and 0xFF)
            assertTrue("Invalid segment length $length", length >= 2 && index + length <= bytes.size)
            index += length

            if (marker == 0xDA) {
                // Walk entropy-coded scan data until next non-stuffed, non-RST marker.
                while (index < bytes.size) {
                    if ((bytes[index].toInt() and 0xFF) != 0xFF) {
                        index += 1
                        continue
                    }
                    val markerStart = index
                    var ffRun = index
                    while (ffRun < bytes.size && (bytes[ffRun].toInt() and 0xFF) == 0xFF) {
                        ffRun += 1
                    }
                    assertTrue("Truncated marker inside scan", ffRun < bytes.size)
                    val nextByte = bytes[ffRun].toInt() and 0xFF
                    if (nextByte == 0x00 || nextByte in 0xD0..0xD7) {
                        index = ffRun + 1
                    } else {
                        index = markerStart
                        break
                    }
                }
            }
        }
        assertTrue("Expected EOI marker in JPEG", sawEoi)
    }
}
