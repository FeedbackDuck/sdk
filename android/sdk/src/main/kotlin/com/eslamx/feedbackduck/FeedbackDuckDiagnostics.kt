package com.eslamx.feedbackduck

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.util.Locale

/** Collects the five diagnostic fields. Call it only when the user taps Send or Preview. */
internal class FeedbackDuckDiagnostics(private val context: Context) {
    fun collect(): FeedbackDiagnostics = FeedbackDiagnostics(
        osVersion = clip(Build.VERSION.RELEASE, FeedbackLimits.MAX_DIAGNOSTIC),
        appVersion = clip(packageInfo()?.versionName, FeedbackLimits.MAX_DIAGNOSTIC),
        build = clip(versionCode(packageInfo()), FeedbackLimits.MAX_DIAGNOSTIC),
        locale = clip(Locale.getDefault().toLanguageTag(), FeedbackLimits.MAX_LOCALE),
    )

    private fun packageInfo(): PackageInfo? = try {
        context.packageManager.getPackageInfo(context.packageName, 0)
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo?): String? {
        info ?: return null
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        return code.toString()
    }

    private fun clip(value: String?, maxLength: Int): String {
        val clean = value.orEmpty().trimFeedbackEdges()
        if (clean.isEmpty()) return FeedbackLimits.UNKNOWN
        return FeedbackLimits.clamp(clean, maxLength)
    }
}
