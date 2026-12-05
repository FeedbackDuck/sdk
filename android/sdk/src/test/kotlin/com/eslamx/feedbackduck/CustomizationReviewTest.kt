package com.eslamx.feedbackduck

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class CustomizationReviewTest {
    private val context: Context = ApplicationProvider.getApplicationContext()

    private fun configure(soundPlayer: FeedbackDuckSoundPlaying = RecordingSoundPlayer()): Job =
        FeedbackDuck.configureInternal(
            context = context,
            config = FeedbackDuckConfig(
                appId = "demo",
                appName = "Demo",
                endpoint = TEST_ENDPOINT,
                bubble = FeedbackDuckTrigger.Off,
                shake = FeedbackDuckTrigger.Off,
            ),
            transport = FeedbackTransport { _, _ -> FeedbackHttpResponse(201, "{}") },
            ioDispatcher = Dispatchers.Unconfined,
            defaultDispatcher = Dispatchers.Unconfined,
            soundPlayer = soundPlayer,
        )

    @Before
    fun reset() {
        FeedbackDuck.resetForTesting()
    }

    @Test
    fun issueLinkTrustsOnlyExactHttpsGitHub() {
        val trusted = listOf(
            "https://github.com/FeedbackDuck/demo/issues/1",
            "HTTPS://GitHub.com/FeedbackDuck/demo/issues/1",
            "https://github.com",
        )
        for (url in trusted) {
            assertTrue("expected trusted: $url", FeedbackDuckIssueLink.isTrustedGitHubUrl(url))
        }

        val rejected = listOf(
            "http://github.com/FeedbackDuck/demo/issues/1",
            "https://gitlab.com/FeedbackDuck/demo/issues/1",
            "https://github.com.evil.test/FeedbackDuck/demo/issues/1",
            "github://FeedbackDuck/demo/issues/1",
            "javascript:alert(1)",
            "not a url",
            null,
        )
        for (url in rejected) {
            assertFalse("expected rejected: $url", FeedbackDuckIssueLink.isTrustedGitHubUrl(url))
        }
    }

    @Test
    fun onlyOwnerNameSlugBuildsALink() {
        assertTrue(FeedbackDuckIssueLink.isValidSlug("FeedbackDuck/demo"))
        assertTrue(FeedbackDuckIssueLink.isValidSlug("a.b/c_d-1"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("demo"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/b/c"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("./demo"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("../demo"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/.."))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/."))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a b/c"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/b c"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("/b"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a//b"))
        assertFalse(FeedbackDuckIssueLink.isValidSlug("a/b?x=1"))

        assertEquals(true, FeedbackDuckIssueLink.url(contextFor("a/b")) != null)
        assertNull(FeedbackDuckIssueLink.url(contextFor("../demo")))
        assertNull(FeedbackDuckIssueLink.url(contextFor("demo")))
    }

    @Test
    fun openQuackPlaysOnceForBubbleAndShakeOnly() = runBlocking {
        val sounds = RecordingSoundPlayer()
        configure(sounds).join()

        FeedbackDuck.present(context, FeedbackDuckOpenTrigger.Bubble)
        assertEquals(0, sounds.openCount)
        FeedbackDuck.markPresented(true)
        assertEquals(1, sounds.openCount)

        // A repeat start callback does not replay the quack.
        FeedbackDuck.markPresented(true)
        assertEquals(1, sounds.openCount)
        FeedbackDuck.markPresented(false)

        FeedbackDuck.present(context, FeedbackDuckOpenTrigger.Programmatic)
        FeedbackDuck.markPresented(true)
        assertEquals(1, sounds.openCount)
        FeedbackDuck.markPresented(false)

        FeedbackDuck.present(context, FeedbackDuckOpenTrigger.Shake)
        FeedbackDuck.markPresented(true)
        assertEquals(2, sounds.openCount)
        FeedbackDuck.markPresented(false)
    }

    private fun contextFor(slug: String): FeedbackDuckIssueContext = FeedbackDuckIssueContext(
        slug = slug,
        typeLabel = "Bug",
        title = "Crash",
        message = "It stops",
        fieldLabel = "Field",
        valueLabel = "Value",
        osLabel = "OS",
        osValue = "Android",
        appVersionLabel = "App",
        appVersionValue = "1.0 (1)",
        languageLabel = "Language",
        languageValue = "en-US",
    )
}

private class RecordingSoundPlayer : FeedbackDuckSoundPlaying {
    var openCount = 0

    override fun playOpen(sounds: FeedbackDuckSounds) {
        openCount += 1
    }

    override fun playSent(sounds: FeedbackDuckSounds) = Unit

    override fun release() = Unit
}