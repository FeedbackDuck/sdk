package com.eslamx.feedbackduck

import android.content.Context
import android.provider.Settings

private const val TEST_LAB_SETTING = "firebase.test.lab"

/**
 * True on a Firebase Test Lab device. Google Play pre-launch reports run there, and the robot
 * crawler taps the bubble and sends empty reports. Firebase documents this check:
 * https://firebase.google.com/docs/test-lab/android/android-studio
 */
internal fun isFirebaseTestLabDevice(context: Context): Boolean =
    runCatching {
        Settings.System.getString(context.contentResolver, TEST_LAB_SETTING) == "true"
    }.getOrDefault(false)
