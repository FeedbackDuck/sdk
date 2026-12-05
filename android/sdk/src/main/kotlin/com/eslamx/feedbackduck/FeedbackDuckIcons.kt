package com.eslamx.feedbackduck

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

@Composable
internal fun BackChevronIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 24.dp,
) {
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    Canvas(
        modifier = modifier
            .size(iconSize)
            .graphicsLayer {
                scaleX = if (isRtl) -1f else 1f
            },
    ) {
        val w = size.width
        val h = size.height
        val path = Path().apply {
            moveTo(w * 0.625f, h * 0.75f)
            lineTo(w * 0.375f, h * 0.50f)
            lineTo(w * 0.625f, h * 0.25f)
        }
        drawPath(
            path = path,
            color = tint,
            style = Stroke(
                width = 1.8.dp.toPx(),
                cap = StrokeCap.Round,
                join = StrokeJoin.Round,
            ),
        )
    }
}

@Composable
internal fun OpenInNewIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 16.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val w = size.width
        val h = size.height
        val stroke = Stroke(
            width = 1.6.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        val arrow = Path().apply {
            moveTo(w * 0.40f, h * 0.60f)
            lineTo(w * 0.76f, h * 0.24f)
            moveTo(w * 0.46f, h * 0.24f)
            lineTo(w * 0.76f, h * 0.24f)
            lineTo(w * 0.76f, h * 0.54f)
        }
        drawPath(path = arrow, color = tint, style = stroke)
        val box = Path().apply {
            moveTo(w * 0.60f, h * 0.80f)
            lineTo(w * 0.20f, h * 0.80f)
            lineTo(w * 0.20f, h * 0.40f)
            lineTo(w * 0.42f, h * 0.40f)
        }
        drawPath(path = box, color = tint, style = stroke)
    }
}

@Composable
internal fun LockNoteIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 18.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val w = size.width
        val h = size.height
        val strokeWidth = 1.6.dp.toPx()
        val stroke = Stroke(width = strokeWidth, cap = StrokeCap.Round, join = StrokeJoin.Round)
        drawRoundRect(
            color = tint,
            topLeft = Offset(w * 0.21f, h * 0.46f),
            size = Size(w * 0.58f, h * 0.42f),
            cornerRadius = CornerRadius(w * 0.08f, w * 0.08f),
            style = stroke,
        )
        val shackle = Path().apply {
            moveTo(w * 0.33f, h * 0.46f)
            lineTo(w * 0.33f, h * 0.31f)
            cubicTo(w * 0.33f, h * 0.14f, w * 0.67f, h * 0.14f, w * 0.67f, h * 0.31f)
            lineTo(w * 0.67f, h * 0.46f)
        }
        drawPath(path = shackle, color = tint, style = stroke)
    }
}

@Composable
internal fun CheckMarkIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 32.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val w = size.width
        val h = size.height
        val path = Path().apply {
            moveTo(w * 0.21f, h * 0.52f)
            lineTo(w * 0.40f, h * 0.71f)
            lineTo(w * 0.79f, h * 0.31f)
        }
        drawPath(
            path = path,
            color = tint,
            style = Stroke(
                width = 2.2.dp.toPx(),
                cap = StrokeCap.Round,
                join = StrokeJoin.Round,
            ),
        )
    }
}

@Composable
internal fun ClockIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 32.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val w = size.width
        val h = size.height
        val stroke = Stroke(
            width = 2.0.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        drawCircle(
            color = tint,
            radius = w * 0.35f,
            center = Offset(w * 0.5f, h * 0.5f),
            style = stroke,
        )
        val hands = Path().apply {
            moveTo(w * 0.50f, h * 0.31f)
            lineTo(w * 0.50f, h * 0.50f)
            lineTo(w * 0.63f, h * 0.58f)
        }
        drawPath(path = hands, color = tint, style = stroke)
    }
}

@Composable
internal fun AlertCircleIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 32.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val w = size.width
        val h = size.height
        val stroke = Stroke(
            width = 2.0.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        drawCircle(
            color = tint,
            radius = w * 0.35f,
            center = Offset(w * 0.5f, h * 0.5f),
            style = stroke,
        )
        drawLine(
            color = tint,
            start = Offset(w * 0.50f, h * 0.33f),
            end = Offset(w * 0.50f, h * 0.54f),
            strokeWidth = 2.0.dp.toPx(),
            cap = StrokeCap.Round,
        )
        drawCircle(
            color = tint,
            radius = 1.5.dp.toPx(),
            center = Offset(w * 0.50f, h * 0.66f),
        )
    }
}

@Composable
internal fun SpinningProgressIndicator(
    color: Color,
    modifier: Modifier = Modifier,
    indicatorSize: Dp = 20.dp,
) {
    val transition = rememberInfiniteTransition(label = "feedback_send_spinner")
    val angle by transition.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 800, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "feedback_send_spinner_angle",
    )
    Canvas(modifier = modifier.size(indicatorSize)) {
        drawArc(
            color = color,
            startAngle = angle,
            sweepAngle = 270f,
            useCenter = false,
            style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round),
        )
    }
}

@Composable
internal fun EditorPenIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 20.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val sx = size.width / 24f
        val sy = size.height / 24f
        val stroke = Stroke(
            width = 1.8.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        drawLine(
            color = tint,
            start = Offset(12f * sx, 20f * sy),
            end = Offset(21f * sx, 20f * sy),
            strokeWidth = stroke.width,
            cap = StrokeCap.Round,
        )
        val pencil = Path().apply {
            moveTo(16.5f * sx, 3.5f * sy)
            quadraticTo(18.6f * sx, 1.4f * sy, 20.7f * sx, 3.5f * sy)
            quadraticTo(21.7f * sx, 5.4f * sy, 19.5f * sx, 6.5f * sy)
            lineTo(7f * sx, 19f * sy)
            lineTo(3f * sx, 20f * sy)
            lineTo(4f * sx, 16f * sy)
            close()
        }
        drawPath(path = pencil, color = tint, style = stroke)
    }
}

@Composable
internal fun EditorBoxIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 20.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val sx = size.width / 24f
        val sy = size.height / 24f
        drawRoundRect(
            color = tint,
            topLeft = Offset(4f * sx, 5f * sy),
            size = Size(16f * sx, 14f * sy),
            cornerRadius = CornerRadius(2f * sx, 2f * sy),
            style = Stroke(
                width = 1.8.dp.toPx(),
                cap = StrokeCap.Round,
                join = StrokeJoin.Round,
            ),
        )
    }
}

@Composable
internal fun EditorHideIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 20.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val sx = size.width / 24f
        val sy = size.height / 24f
        drawRoundRect(
            color = tint,
            topLeft = Offset(4f * sx, 6f * sy),
            size = Size(16f * sx, 12f * sy),
            cornerRadius = CornerRadius(2f * sx, 2f * sy),
        )
    }
}

@Composable
internal fun EditorUndoIcon(
    tint: Color,
    modifier: Modifier = Modifier,
    iconSize: Dp = 20.dp,
) {
    Canvas(modifier = modifier.size(iconSize)) {
        val sx = size.width / 24f
        val sy = size.height / 24f
        val stroke = Stroke(
            width = 1.8.dp.toPx(),
            cap = StrokeCap.Round,
            join = StrokeJoin.Round,
        )
        val arrow = Path().apply {
            moveTo(9f * sx, 14f * sy)
            lineTo(4f * sx, 9f * sy)
            lineTo(9f * sx, 4f * sy)
        }
        drawPath(path = arrow, color = tint, style = stroke)
        val arc = Path().apply {
            moveTo(4f * sx, 9f * sy)
            lineTo(14.5f * sx, 9f * sy)
            cubicTo(
                21.8f * sx,
                9f * sy,
                21.8f * sx,
                20f * sy,
                14.5f * sx,
                20f * sy,
            )
            lineTo(11f * sx, 20f * sy)
        }
        drawPath(path = arc, color = tint, style = stroke)
    }
}

private const val FEEDBACK_DUCK_MARK_PATH =
    "M276 54A84 84 0 0 1 356 112H443A33 33 0 0 1 443 178H360V296A92 92 0 0 1 268 388H184L104 440 " +
        "Q92 447 95 434L114 385A90 90 0 0 1 56 300A90 90 0 0 1 146 210H192V138A84 84 0 0 1 276 54Z " +
        "M292 100A26 26 0 1 0 292 152A26 26 0 1 0 292 100Z " +
        "M122 278A15 15 0 0 1 146 258Q192 316 268 280A15 15 0 0 1 280 308Q184 352 122 278Z"

internal val FeedbackDuckMarkVector: ImageVector by lazy {
    ImageVector.Builder(
        name = "FeedbackDuckMark",
        defaultWidth = 14.dp,
        defaultHeight = 14.dp,
        viewportWidth = 512f,
        viewportHeight = 512f,
    ).apply {
        addPath(
            pathData = PathParser().parsePathString(FEEDBACK_DUCK_MARK_PATH).toNodes(),
            pathFillType = PathFillType.EvenOdd,
            fill = SolidColor(Color.Black),
        )
    }.build()
}
