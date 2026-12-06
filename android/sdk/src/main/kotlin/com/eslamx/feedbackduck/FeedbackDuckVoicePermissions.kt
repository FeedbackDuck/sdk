package com.eslamx.feedbackduck

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build

/**
 * True when the host app manifest declares `RECORD_AUDIO`.
 *
 * The SDK manifest never declares it. This check reads the merged manifest of
 * the host app, so a host that forgets the permission never shows the mic.
 */
internal fun appDeclaresRecordAudio(context: Context): Boolean = try {
    val packageManager = context.packageManager
    val requested = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        packageManager.getPackageInfo(
            context.packageName,
            PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()),
        ).requestedPermissions
    } else {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
            .requestedPermissions
    }
    requested?.contains(Manifest.permission.RECORD_AUDIO) == true
} catch (_: PackageManager.NameNotFoundException) {
    false
}

/**
 * True when the host app holds `RECORD_AUDIO` now.
 *
 * A user can grant the permission in Settings while the form stays open, so
 * the model checks again on each mic tap.
 */
internal fun appHoldsRecordAudio(context: Context): Boolean =
    context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED