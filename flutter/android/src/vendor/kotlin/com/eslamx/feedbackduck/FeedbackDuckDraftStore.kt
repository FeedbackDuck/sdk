package com.eslamx.feedbackduck

import java.io.File
import java.io.IOException
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID

/** One pending report. Keep it until the server returns a 2xx. */
internal data class FeedbackDuckDraft(
    val report: FeedbackReport,
    val createdAtMillis: Long,
    val attemptCount: Int = 0,
    /** True when the last attempt failed for a reason that a later attempt can fix. */
    val lastResultRetryable: Boolean = false,
) {
    fun withAttempt(retryable: Boolean): FeedbackDuckDraft =
        copy(attemptCount = attemptCount + 1, lastResultRetryable = retryable)

    /** True only when the last attempt was retryable. Use it for the one launch retry. */
    fun shouldRetryOnLaunch(): Boolean = attemptCount > 0 && lastResultRetryable

    fun label(): String = report.draftLabel()
}

/** The result of a draft read. A read error is not an empty slot. */
internal sealed interface FeedbackDuckDraftLoad {
    /** No file, or a file that failed to parse and is now quarantined. */
    data object Missing : FeedbackDuckDraftLoad

    data class Found(val draft: FeedbackDuckDraft) : FeedbackDuckDraftLoad

    /** The file exists but the read failed. Do not cache this state and do not overwrite. */
    data object Unknown : FeedbackDuckDraftLoad
}

/** Result of writing to [FeedbackDuckDraftStore]. Write failures never throw into callers. */
internal enum class SaveResult {
    Saved,
    NotSaved,
}

/** Stores one pending draft and the random install ID in a single file. */
@Suppress("TooManyFunctions")
internal class FeedbackDuckDraftStore(
    private val directory: File,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private var cachedInstallId: String? = null
    private var writesRefused: Boolean = false

    private sealed interface StoreState {
        data object Missing : StoreState
        data class Valid(
            val installId: String?,
            val draft: FeedbackDuckDraft?,
            val isLegacyDraftFile: Boolean,
        ) : StoreState
        data object Corrupt : StoreState
        data object UnreadableOrNewerSchema : StoreState
    }

    /** Return the install ID. Generate it once and store it. Never show it in the UI. */
    fun installId(): String {
        cachedInstallId?.let { return it }
        val state = readAndMigrate()
        if (state is StoreState.Valid && state.installId != null) {
            cachedInstallId = state.installId
            return state.installId
        }
        val legacyId = readLegacyInstallId()
        val fresh = legacyId ?: newInstallId()
        cachedInstallId = fresh
        if (!writesRefused && state !is StoreState.UnreadableOrNewerSchema) {
            if (writeStore(installId = fresh, draft = null)) {
                deleteLegacyInstallIdQuietly()
            }
        }
        return fresh
    }

    /** Build a report with a fresh UUID v4 and the stored install ID. */
    @Suppress("LongParameterList")
    fun newReport(
        appId: String,
        type: FeedbackType,
        message: String,
        title: String?,
        email: String?,
        diagnostics: FeedbackDiagnostics,
        isPublicRepo: Boolean = false,
        dictated: Boolean = false,
        screenshotBytes: ByteArray? = null,
        voiceNote: VoiceNote? = null,
        videoClip: VideoClip? = null,
    ): FeedbackReport = FeedbackReport(
        appId = appId,
        reportId = UUID.randomUUID().toString().lowercase(),
        installId = installId(),
        type = type,
        message = message,
        title = title,
        email = email,
        diagnostics = diagnostics,
        dictated = if (dictated || voiceNote?.dictated == true) true else null,
        screenshotBytes = screenshotBytes,
        voiceNote = voiceNote,
        videoClip = videoClip,
    ).normalized().forRepo(isPublicRepo)

    /** Read the pending draft. Quarantine the file only after a parse failure. */
    fun load(): FeedbackDuckDraftLoad {
        return when (val state = readAndMigrate()) {
            StoreState.UnreadableOrNewerSchema -> FeedbackDuckDraftLoad.Unknown
            StoreState.Missing, StoreState.Corrupt -> FeedbackDuckDraftLoad.Missing
            is StoreState.Valid -> {
                val draft = state.draft
                if (draft == null) FeedbackDuckDraftLoad.Missing else FeedbackDuckDraftLoad.Found(draft)
            }
        }
    }

    /** Write the draft with an atomic replace. Never throws into callers. */
    fun save(draft: FeedbackDuckDraft): SaveResult {
        if (writesRefused) return SaveResult.NotSaved
        val existing = readAndMigrate()
        if (writesRefused || existing is StoreState.UnreadableOrNewerSchema) {
            return SaveResult.NotSaved
        }
        val resolvedInstallId = when {
            existing is StoreState.Valid && existing.installId != null -> existing.installId
            else -> cachedInstallId ?: installId()
        }
        cachedInstallId = resolvedInstallId
        if (writesRefused) return SaveResult.NotSaved
        val replacedVideo = (existing as? StoreState.Valid)
            ?.draft?.report?.videoClip
            ?.takeIf { old -> old.file.name != draft.report.videoClip?.file?.name }
        return if (writeStore(installId = resolvedInstallId, draft = draft)) {
            deleteLegacyInstallIdQuietly()
            replacedVideo?.let { deleteQuietly(it.file) }
            SaveResult.Saved
        } else {
            SaveResult.NotSaved
        }
    }

    /** Record an attempt result only if the stored draft still matches [reportId]. */
    fun recordAttemptIfMatching(reportId: String, retryable: Boolean): Boolean {
        if (writesRefused) return false
        val existing = readAndMigrate()
        if (writesRefused || existing !is StoreState.Valid) return false
        val storedDraft = existing.draft ?: return false
        if (storedDraft.report.reportId != reportId) return false
        save(storedDraft.withAttempt(retryable = retryable))
        // Even if updating attemptCount failed to write, the matching draft remains saved on disk.
        return true
    }

    /** Delete the stored draft only when its `reportId` matches. Keeps installId in the file. */
    fun clearDraft(reportId: String): Boolean {
        if (writesRefused) return false
        val state = readAndMigrate()
        if (writesRefused || state !is StoreState.Valid) return false
        val draft = state.draft ?: return false
        if (draft.report.reportId != reportId) return false
        val id = state.installId ?: cachedInstallId ?: newInstallId()
        cachedInstallId = id
        val cleared = writeStore(installId = id, draft = null)
        if (cleared) {
            draft.report.videoClip?.let { deleteQuietly(it.file) }
        }
        return cleared
    }

    /** Delete any stored draft when the user explicitly chooses Discard. Keeps installId in the file. */
    fun discardDraft(): Boolean {
        if (writesRefused) return false
        val state = readAndMigrate()
        if (writesRefused || state !is StoreState.Valid) return false
        val draft = state.draft ?: return false
        val id = state.installId ?: cachedInstallId ?: newInstallId()
        cachedInstallId = id
        val cleared = writeStore(installId = id, draft = null)
        if (cleared) {
            draft.report.videoClip?.let { deleteQuietly(it.file) }
        }
        return cleared
    }

    /**
     * Move one recorded clip from the SDK temporary folder into the draft folder (decision 21).
     * The draft JSON stores only the file name and the duration/size. Null means the file could
     * not be adopted, so the caller keeps the temporary file.
     */
    fun adoptVideoClip(clip: VideoClip): VideoClip? {
        val source = clip.file
        val target = File(directory, newVideoFileName())
        return try {
            directory.mkdirs()
            if (source.absolutePath != target.absolutePath) {
                if (!source.renameTo(target)) {
                    source.copyTo(target, overwrite = true)
                    deleteQuietly(source)
                }
            }
            val size = target.length()
            if (!target.exists() || size <= 0L) {
                null
            } else {
                VideoClip(file = target, durationMs = clip.durationMs, sizeBytes = size, hasAudio = clip.hasAudio)
            }
        } catch (_: IOException) {
            runCatching { target.delete() }
            null
        } catch (_: SecurityException) {
            runCatching { target.delete() }
            null
        }
    }

    /** Delete the sidecar file behind [clip]. Safe to call twice. */
    fun deleteVideoClip(clip: VideoClip?) {
        clip?.let { deleteQuietly(it.file) }
    }

    /** The sidecar file with [name] inside the draft folder, or null for an unsafe name. */
    fun videoFile(name: String): File? {
        if (!VIDEO_NAME_PATTERN.matches(name) || name.contains("..")) return null
        return File(directory, name)
    }

    @Suppress("ReturnCount")
    private fun readAndMigrate(): StoreState {
        val storeFile = File(directory, DRAFT_FILE)
        val rawState = readStoreFile(storeFile)
        val legacyId = readLegacyInstallId()

        return when (rawState) {
            StoreState.UnreadableOrNewerSchema -> {
                if (legacyId != null && cachedInstallId == null) {
                    cachedInstallId = legacyId
                }
                StoreState.UnreadableOrNewerSchema
            }
            StoreState.Corrupt -> {
                quarantine(storeFile)
                if (legacyId != null) {
                    cachedInstallId = legacyId
                    if (!writesRefused && writeStore(installId = legacyId, draft = null)) {
                        deleteLegacyInstallIdQuietly()
                    }
                    StoreState.Valid(installId = legacyId, draft = null, isLegacyDraftFile = false)
                } else {
                    StoreState.Missing
                }
            }
            StoreState.Missing -> {
                if (legacyId != null) {
                    cachedInstallId = legacyId
                    if (!writesRefused && writeStore(installId = legacyId, draft = null)) {
                        deleteLegacyInstallIdQuietly()
                    }
                    StoreState.Valid(installId = legacyId, draft = null, isLegacyDraftFile = false)
                } else {
                    StoreState.Missing
                }
            }
            is StoreState.Valid -> {
                val resolvedId = if (rawState.isLegacyDraftFile) {
                    legacyId ?: rawState.installId ?: cachedInstallId
                } else {
                    rawState.installId ?: legacyId ?: cachedInstallId
                }
                if (resolvedId != null && cachedInstallId == null) {
                    cachedInstallId = resolvedId
                }
                if (rawState.isLegacyDraftFile || File(directory, INSTALL_ID_FILE).exists()) {
                    val idToPersist = resolvedId ?: newInstallId().also { cachedInstallId = it }
                    if (!writesRefused && writeStore(installId = idToPersist, draft = rawState.draft)) {
                        deleteLegacyInstallIdQuietly()
                    }
                    StoreState.Valid(installId = idToPersist, draft = rawState.draft, isLegacyDraftFile = false)
                } else {
                    rawState
                }
            }
        }
    }

    @Suppress("ReturnCount")
    private fun readStoreFile(file: File): StoreState {
        if (!file.exists()) return StoreState.Missing
        val text = readText(file)
        if (text == null) {
            writesRefused = true
            return StoreState.UnreadableOrNewerSchema
        }
        val root = FeedbackJson.parseObject(text) ?: return StoreState.Corrupt
        val schemaVersion = (FeedbackJson.objectField(root, "schemaVersion") as? JsonValue.IntValue)?.value
            ?: return StoreState.Corrupt
        if (schemaVersion > SCHEMA_VERSION) {
            writesRefused = true
            return StoreState.UnreadableOrNewerSchema
        }
        if (schemaVersion < 1L) return StoreState.Corrupt

        val hasInstallId = root.values.containsKey("installId")
        val parsedInstallId = if (hasInstallId) {
            FeedbackJson.textField(root, "installId")?.takeIf { INSTALL_ID_PATTERN.matches(it) }
                ?: return StoreState.Corrupt
        } else {
            null
        }

        if (root.values.containsKey("draft")) {
            val draftObj = FeedbackJson.objectField(root, "draft") ?: return StoreState.Corrupt
            val draft = decodeDraftFields(draftObj) ?: return StoreState.Corrupt
            val resolvedId = parsedInstallId
                ?: draft.report.installId.takeIf { INSTALL_ID_PATTERN.matches(it) }
                ?: return StoreState.Corrupt
            return StoreState.Valid(installId = resolvedId, draft = draft, isLegacyDraftFile = false)
        }

        if (root.values.containsKey("report")) {
            val draft = decodeDraftFields(root) ?: return StoreState.Corrupt
            val legacyReportId = draft.report.installId.takeIf { INSTALL_ID_PATTERN.matches(it) }
            return StoreState.Valid(installId = legacyReportId, draft = draft, isLegacyDraftFile = true)
        }

        val resolvedId = parsedInstallId ?: return StoreState.Corrupt
        return StoreState.Valid(installId = resolvedId, draft = null, isLegacyDraftFile = false)
    }

    private fun readLegacyInstallId(): String? {
        val legacyFile = File(directory, INSTALL_ID_FILE)
        if (!legacyFile.exists()) return null
        return readText(legacyFile)?.takeIf { INSTALL_ID_PATTERN.matches(it) }
    }

    private fun deleteLegacyInstallIdQuietly() {
        val legacyFile = File(directory, INSTALL_ID_FILE)
        try {
            if (legacyFile.exists()) {
                legacyFile.delete()
            }
        } catch (_: SecurityException) {
            // Best-effort cleanup after migration.
        }
    }

    private fun readText(file: File): String? = try {
        file.readText(Charsets.UTF_8).trim()
    } catch (_: IOException) {
        null
    } catch (_: SecurityException) {
        null
    }

    private fun writeStore(installId: String, draft: FeedbackDuckDraft?): Boolean =
        writeAtomically(File(directory, DRAFT_FILE), encodeStore(installId, draft))

    private fun encodeStore(installId: String, draft: FeedbackDuckDraft?): String {
        val root = linkedMapOf<String, JsonValue>(
            "schemaVersion" to JsonValue.IntValue(SCHEMA_VERSION),
            "installId" to JsonValue.TextValue(installId),
        )
        if (draft != null) {
            root["draft"] = encodeDraftFields(draft)
        }
        return FeedbackJson.stringify(JsonValue.ObjectValue(root))
    }

    private fun encodeDraftFields(draft: FeedbackDuckDraft): JsonValue.ObjectValue {
        val fields = linkedMapOf<String, JsonValue>(
            "createdAtMillis" to JsonValue.IntValue(draft.createdAtMillis),
            "attemptCount" to JsonValue.IntValue(draft.attemptCount.toLong()),
            "lastResultRetryable" to JsonValue.BoolValue(draft.lastResultRetryable),
            "report" to FeedbackJson.reportValue(draft.report),
        )
        draft.report.screenshotBytes?.let { bytes ->
            fields["screenshot"] = JsonValue.TextValue(Base64.getEncoder().encodeToString(bytes))
        }
        draft.report.voiceNote?.let { note ->
            fields["voiceNote"] = JsonValue.ObjectValue(
                linkedMapOf(
                    "audio" to JsonValue.TextValue(Base64.getEncoder().encodeToString(note.m4aBytes)),
                    "durationMs" to JsonValue.IntValue(note.durationMs.toLong()),
                    "dictated" to JsonValue.BoolValue(note.dictated),
                ),
            )
        }
        // The clip lives in a sidecar `.mp4` in this folder. The JSON keeps a relative name only.
        draft.report.videoClip?.let { clip ->
            fields["video"] = JsonValue.ObjectValue(
                linkedMapOf(
                    "file" to JsonValue.TextValue(clip.file.name),
                    "durationMs" to JsonValue.IntValue(clip.durationMs),
                    "sizeBytes" to JsonValue.IntValue(clip.sizeBytes),
                    "hasAudio" to JsonValue.BoolValue(clip.hasAudio),
                ),
            )
        }
        return JsonValue.ObjectValue(fields)
    }

    @Suppress("ReturnCount")
    private fun decodeDraftFields(root: JsonValue?): FeedbackDuckDraft? {
        val report = decodeReport(FeedbackJson.objectField(root, "report"), root) ?: return null
        return FeedbackDuckDraft(
            report = report,
            createdAtMillis = FeedbackJson.intField(root, "createdAtMillis") ?: clock(),
            attemptCount = FeedbackJson.intField(root, "attemptCount")?.toInt() ?: 0,
            lastResultRetryable = FeedbackJson.boolField(root, "lastResultRetryable") ?: false,
        )
    }

    @Suppress("ReturnCount")
    private fun decodeReport(value: JsonValue?, draftRoot: JsonValue?): FeedbackReport? {
        val type = FeedbackJson.textField(value, "type")
            ?.let { wire -> FeedbackType.entries.firstOrNull { it.wire == wire } }
            ?: return null
        val diagnostics = FeedbackJson.objectField(value, "diagnostics") ?: return null
        val screenshotBase64 = FeedbackJson.textField(draftRoot, "screenshot")
            ?: FeedbackJson.textField(value, "screenshot")
        val screenshotBytes = screenshotBase64?.let { decodeBase64(it) }
        val voiceNote = decodeVoiceNote(FeedbackJson.objectField(draftRoot, "voiceNote"))
        return FeedbackReport(
            appId = FeedbackJson.textField(value, "appId") ?: return null,
            reportId = FeedbackJson.textField(value, "reportId") ?: return null,
            installId = FeedbackJson.textField(value, "installId") ?: return null,
            type = type,
            message = FeedbackJson.textField(value, "message") ?: return null,
            title = FeedbackJson.textField(value, "title"),
            email = FeedbackJson.textField(value, "email"),
            diagnostics = FeedbackDiagnostics(
                osVersion = FeedbackJson.textField(diagnostics, "osVersion") ?: return null,
                appVersion = FeedbackJson.textField(diagnostics, "appVersion") ?: return null,
                build = FeedbackJson.textField(diagnostics, "build") ?: return null,
                locale = FeedbackJson.textField(diagnostics, "locale") ?: return null,
                platform = FeedbackJson.textField(diagnostics, "platform") ?: FeedbackLimits.PLATFORM_ANDROID,
            ),
            dictated = FeedbackJson.boolField(value, "dictated")?.takeIf { it },
            screenshotBytes = screenshotBytes,
            voiceNote = voiceNote,
            videoClip = decodeVideoClip(FeedbackJson.objectField(draftRoot, "video")),
        )
    }

    private fun decodeVoiceNote(value: JsonValue?): VoiceNote? {
        val encoded = FeedbackJson.textField(value, "audio") ?: return null
        val bytes = decodeBase64(encoded) ?: return null
        val durationMs = FeedbackJson.intField(value, "durationMs")?.toInt() ?: return null
        val dictated = FeedbackJson.boolField(value, "dictated") ?: false
        return VoiceNote(m4aBytes = bytes, durationMs = durationMs, dictated = dictated)
    }

    /**
     * A missing or broken sidecar file drops the clip silently (decision 21). The rest of the
     * draft still loads, so the user keeps the text.
     */
    private fun decodeVideoClip(value: JsonValue?): VideoClip? {
        if (value == null) return null
        val name = FeedbackJson.textField(value, "file") ?: return null
        val file = videoFile(name) ?: return null
        val durationMs = FeedbackJson.intField(value, "durationMs") ?: return null
        val sizeBytes = FeedbackJson.intField(value, "sizeBytes") ?: return null
        if (durationMs <= 0L || sizeBytes <= 0L) return null
        if (!file.isFile || file.length() <= 0L) return null
        val hasAudio = FeedbackJson.boolField(value, "hasAudio") ?: false
        return VideoClip(file = file, durationMs = durationMs, sizeBytes = file.length(), hasAudio = hasAudio)
    }

    private fun decodeBase64(value: String): ByteArray? = try {
        Base64.getDecoder().decode(value)
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun newInstallId(): String {
        val bytes = ByteArray(INSTALL_ID_BYTES)
        SecureRandom().nextBytes(bytes)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }

    private fun newVideoFileName(): String = "$VIDEO_FILE_PREFIX${UUID.randomUUID()}$VIDEO_FILE_SUFFIX"

    private fun deleteQuietly(file: File) {
        try {
            if (file.exists()) {
                file.delete()
            }
        } catch (_: SecurityException) {
            // Best-effort cleanup. A leftover file expires with the draft folder.
        }
    }

    private fun writeAtomically(target: File, text: String): Boolean {
        val temporary = File(directory, target.name + ".tmp")
        return try {
            directory.mkdirs()
            temporary.writeText(text, Charsets.UTF_8)
            if (!temporary.renameTo(target)) {
                temporary.copyTo(target, overwrite = true)
                temporary.delete()
            }
            true
        } catch (_: IOException) {
            runCatching { temporary.delete() }
            false
        } catch (_: SecurityException) {
            runCatching { temporary.delete() }
            false
        }
    }

    private fun quarantine(file: File) {
        try {
            val corrupt = File(directory, file.name + ".corrupt")
            corrupt.delete()
            file.renameTo(corrupt)
        } catch (_: SecurityException) {
            // Never throw into callers.
        }
    }

    companion object {
        const val DRAFT_FILE = "feedback-duck-draft.json"
        const val INSTALL_ID_FILE = "feedback-duck-install-id.txt"

        /** Schema 4 adds the screen video sidecar (decision 21). Older drafts still load. */
        const val SCHEMA_VERSION = 4L
        internal const val VIDEO_FILE_PREFIX = "feedback-duck-video-"
        internal const val VIDEO_FILE_SUFFIX = ".mp4"
        private const val INSTALL_ID_BYTES = 16
        private val INSTALL_ID_PATTERN = Regex("^[A-Za-z0-9_-]{16,64}$")
        private val VIDEO_NAME_PATTERN = Regex("^[A-Za-z0-9._-]{1,128}\\.mp4$")
    }
}
