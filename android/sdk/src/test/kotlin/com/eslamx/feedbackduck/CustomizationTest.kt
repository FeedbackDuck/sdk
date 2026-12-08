package com.eslamx.feedbackduck

import android.content.Context
import android.graphics.Bitmap
import android.media.AudioManager
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class CustomizationTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    @Test
    fun publicRepoEnablesPublicModeAndHidesFields() {
        val publicRepo = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = TEST_ENDPOINT,
            publicRepo = FeedbackDuckPublicRepo("FeedbackDuck/demo"),
        )
        assertTrue(publicRepo.isPublic)
        assertTrue(publicRepo.hasPublicRepoSlug)
        assertEquals(FeedbackDuckFieldMode.Off, publicRepo.effectiveFields.screenshot)
        assertEquals(FeedbackDuckFieldMode.Off, publicRepo.effectiveFields.email)
        assertEquals(FeedbackDuckVoiceMode.Off, publicRepo.effectiveFields.voice)
        assertFalse(publicRepo.effectiveFields.markup)

        val publicWithVoice = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = TEST_ENDPOINT,
            fields = FeedbackDuckFields(voice = FeedbackDuckVoiceMode.Optional),
            publicRepo = FeedbackDuckPublicRepo("FeedbackDuck/demo"),
        )
        assertEquals(FeedbackDuckVoiceMode.Off, publicWithVoice.effectiveFields.voice)

        val defaults = FeedbackDuckConfig(appId = "demo", appName = "Demo", endpoint = TEST_ENDPOINT)
        assertEquals(FeedbackDuckFieldMode.Optional, defaults.effectiveFields.screenshot)
        assertEquals(FeedbackDuckVoiceMode.Off, defaults.effectiveFields.voice)
        assertFalse(defaults.isPublic)

        val voiceEnabled = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = TEST_ENDPOINT,
            fields = FeedbackDuckFields(voice = FeedbackDuckVoiceMode.Optional),
        )
        assertEquals(FeedbackDuckVoiceMode.Optional, voiceEnabled.effectiveFields.voice)
    }

    @Test
    fun videoModeDefaultsToOffAndIsForcedOffOnPublicRepos() {
        val defaults = FeedbackDuckConfig(appId = "demo", appName = "Demo", endpoint = TEST_ENDPOINT)
        assertEquals(FeedbackDuckVideoMode.Off, defaults.fields.video)
        assertEquals(FeedbackDuckVideoMode.Off, defaults.effectiveFields.video)

        val videoEnabled = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = TEST_ENDPOINT,
            fields = FeedbackDuckFields(video = FeedbackDuckVideoMode.Optional),
        )
        assertEquals(FeedbackDuckVideoMode.Optional, videoEnabled.effectiveFields.video)

        val publicWithVideo = FeedbackDuckConfig(
            appId = "demo",
            appName = "Demo",
            endpoint = TEST_ENDPOINT,
            fields = FeedbackDuckFields(video = FeedbackDuckVideoMode.Optional),
            publicRepo = FeedbackDuckPublicRepo("FeedbackDuck/demo"),
        )
        assertEquals(FeedbackDuckVideoMode.Off, publicWithVideo.effectiveFields.video)
    }

    @Test
    fun previewPlacementDefaultsToInlineAndReachesUiState() {
        val config = FeedbackDuckConfig(appId = "demo", appName = "Demo", endpoint = TEST_ENDPOINT)
        assertEquals(FeedbackDuckPreviewPlacement.Inline, config.previewPlacement)
        assertEquals(FeedbackDuckPreviewPlacement.Inline, newModel(config).uiState.value.previewPlacement)

        val topBar = config.copy(previewPlacement = FeedbackDuckPreviewPlacement.TopBar)
        assertEquals(FeedbackDuckPreviewPlacement.TopBar, newModel(topBar).uiState.value.previewPlacement)
    }

    @Test
    fun typeListKeepsOrderAndDropsDuplicates() {
        assertEquals(
            listOf(FeedbackDuckTypeKind.Bug, FeedbackDuckTypeKind.Idea, FeedbackDuckTypeKind.Other),
            FeedbackDuckTypeOption.normalized(emptyList()).map { it.kind },
        )

        val normalized = FeedbackDuckTypeOption.normalized(
            listOf(
                FeedbackDuckTypeOption(FeedbackDuckTypeKind.Idea, label = "Problem"),
                FeedbackDuckTypeOption(FeedbackDuckTypeKind.Bug),
                FeedbackDuckTypeOption(FeedbackDuckTypeKind.Idea, label = "Duplicate"),
            ),
        )
        assertEquals(listOf(FeedbackDuckTypeKind.Idea, FeedbackDuckTypeKind.Bug), normalized.map { it.kind })
        assertEquals("Problem", normalized.first().label)
    }

    @Test
    fun soundGateCoversDisabledNilAndRingerMode() {
        assertTrue(
            FeedbackDuckSoundGate.shouldPlay(
                enabled = true,
                source = FeedbackDuckSoundSource.Bundled,
                ringerMode = AudioManager.RINGER_MODE_NORMAL,
            ),
        )
        assertFalse(
            FeedbackDuckSoundGate.shouldPlay(
                enabled = false,
                source = FeedbackDuckSoundSource.Bundled,
                ringerMode = AudioManager.RINGER_MODE_NORMAL,
            ),
        )
        assertFalse(
            FeedbackDuckSoundGate.shouldPlay(
                enabled = true,
                source = null,
                ringerMode = AudioManager.RINGER_MODE_NORMAL,
            ),
        )
        assertFalse(
            FeedbackDuckSoundGate.shouldPlay(
                enabled = true,
                source = FeedbackDuckSoundSource.Bundled,
                ringerMode = AudioManager.RINGER_MODE_SILENT,
            ),
        )
        assertFalse(
            FeedbackDuckSoundGate.shouldPlay(
                enabled = true,
                source = FeedbackDuckSoundSource.Bundled,
                ringerMode = AudioManager.RINGER_MODE_VIBRATE,
            ),
        )
    }

    @Test
    fun stringLookupUsesOverridesThenSdkDefaults() {
        val strings = FeedbackDuckStrings(
            context = context,
            appName = "Demo",
            overrides = mapOf("feedback.row.title" to "Send a note to {app}"),
        )
        assertEquals("Send a note to Demo", strings.get("feedback.row.title"))
        assertEquals("Idea", strings.get("feedback.type.idea"))
        assertEquals(
            "Send a note to Demo",
            strings.getByResourceId(R.string.feedback_row_title),
        )
        val voiceKeys = listOf(
            "feedback.form.voice.mic",
            "feedback.form.voice.stop",
            "feedback.form.voice.permission_denied",
            "feedback.form.voice.attach",
            "feedback.form.voice.title",
            "feedback.form.voice.delete",
            "feedback.preview.voice_note",
            "feedback.form.error.audio_invalid",
        )
        for (key in voiceKeys) {
            val resolved = strings.get(key)
            assertTrue("Missing resolution for $key", resolved.isNotBlank() && resolved != key)
        }
    }

    @Test
    fun requiredFieldsBlockPreviewUntilFilled() = runBlocking {
        val model = newModel(
            config = FeedbackDuckConfig(
                appId = "demo",
                appName = "Demo",
                endpoint = TEST_ENDPOINT,
                fields = FeedbackDuckFields(
                    title = FeedbackDuckFieldMode.Required,
                    email = FeedbackDuckFieldMode.Required,
                ),
            ),
        )
        model.onMessageChanged("The app stops")
        assertFalse(model.uiState.value.canPreview)

        model.onTitleChanged("Crash")
        assertFalse(model.uiState.value.canPreview)

        model.onEmailChanged("not-an-email")
        assertTrue(model.uiState.value.canPreview)
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Form, model.uiState.value.screen)

        model.onEmailChanged("me@example.com")
        model.onPreviewTapped().join()
        assertEquals(FeedbackDuckScreen.Preview, model.uiState.value.screen)
    }

    @Test
    fun requiredScreenshotBlocksPreviewUntilAttached() {
        val capture = Bitmap.createBitmap(2, 2, Bitmap.Config.ARGB_8888)
        val model = newModel(
            config = FeedbackDuckConfig(
                appId = "demo",
                appName = "Demo",
                endpoint = TEST_ENDPOINT,
                fields = FeedbackDuckFields(screenshot = FeedbackDuckFieldMode.Required),
            ),
            initialCapture = capture,
        )
        model.onMessageChanged("Look at this")
        assertTrue(model.uiState.value.isScreenshotAttached)
        assertTrue(model.uiState.value.canPreview)

        model.onScreenshotToggled(false)
        assertFalse(model.uiState.value.canPreview)
    }

    @Test
    fun prefilledIssueVectorsMatchContract() {
        val vectors = JSONObject(locateVectorsFile().readText(Charsets.UTF_8))
        val cases = vectors.getJSONArray("prefilledIssue")
        for (index in 0 until cases.length()) {
            val item = cases.getJSONObject(index)
            val name = item.getString("name")
            val labels = item.getJSONObject("labels")
            val values = item.getJSONObject("values")
            val message = expandString(item, "message").orEmpty()
            val title = expandString(item, "title")
            val context = FeedbackDuckIssueContext(
                slug = item.getString("slug"),
                typeLabel = item.getString("typeLabel"),
                title = title,
                message = message,
                fieldLabel = labels.getString("field"),
                valueLabel = labels.getString("value"),
                osLabel = labels.getString("os"),
                osValue = values.getString("os"),
                appVersionLabel = labels.getString("appVersion"),
                appVersionValue = values.getString("appVersion"),
                languageLabel = labels.getString("language"),
                languageValue = values.getString("language"),
            )
            val actualTitle = FeedbackDuckIssueLink.title(context)
            val expect = item.getJSONObject("expect")
            if (expect.has("title") && !expect.isNull("title")) {
                assertEquals("Vector '$name' title", expect.getString("title"), actualTitle)
            }
            if (expect.has("titleStartsWith")) {
                assertTrue("Vector '$name' title prefix", actualTitle.startsWith(expect.getString("titleStartsWith")))
            }
            if (expect.has("titleCodePoints")) {
                assertEquals(
                    "Vector '$name' title length",
                    expect.getInt("titleCodePoints"),
                    FeedbackLimits.codePointCount(actualTitle),
                )
            }
            val body = FeedbackDuckIssueLink.body(context, message)
            if (expect.has("bodyStartsWith")) {
                assertTrue("Vector '$name' body prefix", body.startsWith(expect.getString("bodyStartsWith")))
            }
            val url = FeedbackDuckIssueLink.url(context)
            assertNotNull("Vector '$name' URL", url)
            if (expect.has("urlStartsWith")) {
                assertTrue("Vector '$name' URL prefix", url!!.startsWith(expect.getString("urlStartsWith")))
            }
            if (expect.has("urlBytesUnder")) {
                assertTrue(
                    "Vector '$name' URL length ${url!!.toByteArray(Charsets.UTF_8).size}",
                    url.toByteArray(Charsets.UTF_8).size < expect.getInt("urlBytesUnder"),
                )
            }
        }
    }

    @Test
    fun percentEncodingUsesRfc3986AndUtf8() {
        assertEquals("a%20b%2Fc%3Fd%3De%26f", FeedbackDuckIssueLink.percentEncode("a b/c?d=e&f"))
        assertEquals("caf%C3%A9%2F%F0%9F%A6%86", FeedbackDuckIssueLink.percentEncode("café/🦆"))
    }

    private fun newModel(
        config: FeedbackDuckConfig,
        initialCapture: Bitmap? = null,
    ): FeedbackDuckFormModel {
        val store = FeedbackDuckDraftStore(Files.createTempDirectory("feedback-duck-custom").toFile())
        val client = FeedbackDuckClient(
            transport = FeedbackTransport { FeedbackHttpResponse(201, "{}") },
            isPublicRepo = config.isPublic,
            endpoint = TEST_ENDPOINT,
        )
        return FeedbackDuckFormModel(
            config = config,
            strings = FeedbackDuckStrings(context, config.appName, config.strings),
            types = config.resolvedTypes,
            draftStore = store,
            client = client,
            diagnosticsProvider = {
                FeedbackDiagnostics(
                    osVersion = "36",
                    appVersion = "1.5.1",
                    build = "15",
                    locale = "en-US",
                )
            },
            scope = kotlinx.coroutines.CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
            initialCapture = initialCapture,
        )
    }

    private fun expandString(obj: JSONObject, key: String): String? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.get(key)
        return when (raw) {
            is String -> raw
            is JSONObject -> raw.getString("repeat").repeat(raw.getInt("count"))
            else -> error("Unsupported field type for $key: $raw")
        }
    }

    private fun locateVectorsFile(): File {
        val start = File(System.getProperty("user.dir") ?: ".").absoluteFile
        val candidates = listOf(
            File(start, "../../contract/vectors.json"),
            File(start, "../contract/vectors.json"),
            File(start, "contract/vectors.json"),
        )
        return candidates.firstOrNull { it.isFile }
            ?: error("Could not locate contract/vectors.json from ${start.absolutePath}")
    }
}