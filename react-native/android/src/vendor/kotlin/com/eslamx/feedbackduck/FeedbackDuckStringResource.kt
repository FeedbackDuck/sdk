package com.eslamx.feedbackduck

import androidx.compose.runtime.Composable

/**
 * Drop-in replacement for `androidx.compose.ui.res.stringResource`. It routes every
 * SDK string through the override-aware [FeedbackDuckStrings] resolver.
 */
@Composable
internal fun stringResource(id: Int, vararg formatArgs: Any): String =
    LocalFeedbackDuckStrings.current.getByResourceId(id, *formatArgs)