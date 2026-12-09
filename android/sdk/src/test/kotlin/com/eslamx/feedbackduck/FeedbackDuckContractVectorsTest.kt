package com.eslamx.feedbackduck

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class FeedbackDuckContractVectorsTest {
    private val vectors: JSONObject by lazy {
        val file = locateVectorsFile()
        JSONObject(file.readText(Charsets.UTF_8))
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

    private fun expandString(obj: JSONObject, key: String): String? {
        if (!obj.has(key) || obj.isNull(key)) return null
        val raw = obj.get(key)
        return when (raw) {
            is String -> raw
            is JSONObject -> raw.getString("repeat").repeat(raw.getInt("count"))
            else -> error("Unsupported field type for $key: $raw")
        }
    }

    private fun fixedDiagnostics(): FeedbackDiagnostics {
        val fixed = vectors.getJSONObject("fixed")
        val diag = fixed.getJSONObject("diagnostics")
        return FeedbackDiagnostics(
            osVersion = diag.getString("osVersion"),
            appVersion = diag.getString("appVersion"),
            build = diag.getString("build"),
            locale = diag.getString("locale"),
            platform = diag.getString("platform"),
        )
    }

    @Test
    fun allValidationVectorsPass() {
        val fixed = vectors.getJSONObject("fixed")
        val appId = fixed.getString("appId")
        val installId = fixed.getString("installId")
        val reportId = fixed.getString("reportId")
        val diagnostics = fixedDiagnostics()
        val cases = vectors.getJSONArray("validation")

        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val name = item.getString("name")
            val input = item.getJSONObject("input")
            val isPublicRepo = item.getBoolean("isPublicRepo")
            val expect = item.getJSONObject("expect")

            val screenshotBytes = if (item.has("screenshotBytes") && !item.isNull("screenshotBytes")) {
                ByteArray(item.getInt("screenshotBytes")) { 0x42 }
            } else {
                null
            }
            val dictatedInput = input.optBoolean("dictated", false)
            val voiceNote = if (item.has("audioBytes") && !item.isNull("audioBytes")) {
                VoiceNote(
                    m4aBytes = ByteArray(item.getInt("audioBytes")) { 0x24 },
                    durationMs = item.optInt("audioDurationMs", 1000),
                    dictated = dictatedInput,
                )
            } else {
                null
            }

            val type = FeedbackType.entries.first { it.wire == input.getString("type") }
            val report = FeedbackReport(
                appId = appId,
                reportId = reportId,
                installId = installId,
                type = type,
                message = expandString(input, "message").orEmpty(),
                title = expandString(input, "title"),
                email = expandString(input, "email"),
                diagnostics = diagnostics,
                dictated = if (dictatedInput) true else null,
                screenshotBytes = screenshotBytes,
                voiceNote = voiceNote,
            )

            val problem = report.validationProblem(isPublicRepo = isPublicRepo)
            val expectKeys = expect.keys().asSequence().toList()
            if (expect.getBoolean("ok")) {
                assertNull("Expected ok for vector '$name' but got $problem", problem)
                val normalized = report.forRepo(isPublicRepo).normalized()
                for (key in expectKeys) {
                    when (key) {
                        "ok" -> Unit
                        "message" -> assertEquals("Vector '$name' message", expect.getString("message"), normalized.message)
                        "title" -> {
                            val expectedTitle = if (expect.isNull("title")) null else expect.getString("title")
                            assertEquals("Vector '$name' title", expectedTitle, normalized.title)
                        }
                        "email" -> {
                            val expectedEmail = if (expect.isNull("email")) null else expect.getString("email")
                            assertEquals("Vector '$name' email", expectedEmail, normalized.email)
                        }
                        "dictated" -> {
                            val expectedDictated = if (expect.isNull("dictated")) null else expect.getBoolean("dictated")
                            assertEquals("Vector '$name' dictated", expectedDictated, normalized.dictated)
                        }
                        else -> error("Unhandled validation expect key '$key' in vector '$name'")
                    }
                }
            } else {
                assertNotNull("Expected error for vector '$name'", problem)
                for (key in expectKeys) {
                    when (key) {
                        "ok" -> Unit
                        "error" -> {
                            val expectedError = when (expect.getString("error")) {
                                "messageEmpty" -> FeedbackProblem.EMPTY_MESSAGE
                                "messageTooLong" -> FeedbackProblem.MESSAGE_TOO_LONG
                                "titleTooLong" -> FeedbackProblem.TITLE_TOO_LONG
                                "emailInvalid" -> FeedbackProblem.INVALID_EMAIL
                                "bodyTooLarge" -> FeedbackProblem.BODY_TOO_LARGE
                                "screenshotTooLarge" -> FeedbackProblem.SCREENSHOT_TOO_LARGE
                                "audioTooLarge" -> FeedbackProblem.AUDIO_TOO_LARGE
                                "audioTooLong" -> FeedbackProblem.AUDIO_TOO_LONG
                                "audioInvalid" -> FeedbackProblem.AUDIO_INVALID
                                else -> error("Unknown expected error in '$name': ${expect.getString("error")}")
                            }
                            assertEquals("Vector '$name' error", expectedError, problem)
                        }
                        else -> error("Unhandled validation expect key '$key' in vector '$name'")
                    }
                }
            }
        }
    }

    @Test
    fun allStatusVectorsPass() {
        val fallbackReportId = vectors.getJSONObject("fixed").getString("reportId")
        val cases = vectors.getJSONArray("status")

        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val name = item.getString("name")
            val status = item.getInt("status")
            val body = item.optString("body", "")
            val retryAfterHeader = if (item.has("retryAfter") && !item.isNull("retryAfter")) {
                item.getString("retryAfter")
            } else {
                null
            }
            val retryAfterSeconds = FeedbackDuckResult.parseRetryAfterHeader(retryAfterHeader)
            val actual = FeedbackDuckResult.fromStatus(
                status = status,
                body = body,
                retryAfterSeconds = retryAfterSeconds,
                fallbackReportId = fallbackReportId,
            )

            val expect = item.getJSONObject("expect")
            val kind = expect.getString("kind")
            for (key in expect.keys().asSequence().toList()) {
                when (key) {
                    "kind" -> when (kind) {
                        "delivered" -> assertEquals("Vector '$name' kind", FeedbackDuckResult.Delivered::class.java, actual::class.java)
                        "rejected" -> assertEquals("Vector '$name' kind", FeedbackDuckResult.Rejected::class.java, actual::class.java)
                        "disabled" -> assertEquals("Vector '$name'", FeedbackDuckResult.Disabled, actual)
                        "tooLarge" -> assertEquals("Vector '$name'", FeedbackDuckResult.TooLarge, actual)
                        "retry" -> assertEquals("Vector '$name' kind", FeedbackDuckResult.Retry::class.java, actual::class.java)
                        "unexpected" -> assertEquals("Vector '$name' kind", FeedbackDuckResult.Unexpected::class.java, actual::class.java)
                        else -> error("Unknown expected kind in '$name': $kind")
                    }
                    "reportId" -> {
                        val delivered = actual as FeedbackDuckResult.Delivered
                        val expectedReportId = if (expect.isNull("reportId")) null else expect.getString("reportId")
                        assertEquals("Vector '$name' reportId", expectedReportId, delivered.reportId)
                    }
                    "issueUrl" -> {
                        val delivered = actual as FeedbackDuckResult.Delivered
                        val expectedIssueUrl = if (expect.isNull("issueUrl")) null else expect.getString("issueUrl")
                        assertEquals("Vector '$name' issueUrl", expectedIssueUrl, delivered.issueUrl)
                    }
                    "field" -> {
                        val rejected = actual as FeedbackDuckResult.Rejected
                        val expectedField = if (expect.isNull("field")) null else expect.getString("field")
                        assertEquals("Vector '$name' field", expectedField, rejected.field)
                    }
                    "retryAfter" -> {
                        val retry = actual as FeedbackDuckResult.Retry
                        val expectedRetryAfter = if (expect.isNull("retryAfter")) null else expect.getLong("retryAfter")
                        assertEquals("Vector '$name' retryAfter", expectedRetryAfter, retry.afterSeconds)
                    }
                    "status" -> {
                        val expectedStatus = expect.getInt("status")
                        when (actual) {
                            is FeedbackDuckResult.Unexpected -> assertEquals("Vector '$name' status", expectedStatus, actual.status)
                            is FeedbackDuckResult.Rejected -> assertEquals("Vector '$name' status", expectedStatus, actual.status)
                            else -> error("Unexpected status assertion on $actual for vector '$name'")
                        }
                    }
                    else -> error("Unhandled status expect key '$key' in vector '$name'")
                }
            }
            if (kind == "delivered" && !expect.has("reportId")) {
                assertEquals("Vector '$name' default reportId", fallbackReportId, (actual as FeedbackDuckResult.Delivered).reportId)
            }
        }
    }

    @Test
    fun allDraftLabelVectorsPass() {
        val cases = vectors.getJSONArray("draftLabel")
        for (i in 0 until cases.length()) {
            val item = cases.getJSONObject(i)
            val name = item.getString("name")
            val title = expandString(item, "title")
            val message = expandString(item, "message").orEmpty()
            val expected = expandString(item, "expect")
            val actual = FeedbackReport.draftLabelFor(title = title, message = message)
            assertEquals("Vector '$name'", expected, actual)
        }
    }
}
