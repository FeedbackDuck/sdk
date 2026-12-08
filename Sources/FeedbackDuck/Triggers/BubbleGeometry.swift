import CoreGraphics

/// Pure geometry math for the 52 pt floating bubble, edge snapping, and clamping.
enum BubbleGeometry {
    static let diameter: CGFloat = 52
    static let radius: CGFloat = diameter / 2
    static let edgeMargin: CGFloat = 12
    static let topMargin: CGFloat = 12
    static let markBoxSize: CGFloat = 36.5
    static let markOpticalOffset = CGPoint(x: -0.7, y: 0.55)

    struct SafeMargins: Sendable, Equatable {
        let top: CGFloat
        let left: CGFloat
        let bottom: CGFloat
        let right: CGFloat

        static let zero = SafeMargins(top: 0, left: 0, bottom: 0, right: 0)
    }

    static func center(
        for position: BubblePosition,
        containerSize: CGSize,
        safeMargins: SafeMargins,
        bottomInset: CGFloat,
        isRTL: Bool
    ) -> CGPoint {
        let centerX = snappedX(
            for: position.edge,
            containerWidth: containerSize.width,
            safeMargins: safeMargins,
            isRTL: isRTL
        )
        let rawY = containerSize.height * CGFloat(position.verticalFraction)
        let centerY = clampedY(
            rawY,
            containerHeight: containerSize.height,
            safeMargins: safeMargins,
            bottomInset: bottomInset
        )
        return CGPoint(x: centerX, y: centerY)
    }

    static func clampedDragCenter(
        _ point: CGPoint,
        containerSize: CGSize,
        safeMargins: SafeMargins,
        bottomInset: CGFloat
    ) -> CGPoint {
        let minX = safeMargins.left + edgeMargin + radius
        let maxX = max(minX, containerSize.width - safeMargins.right - edgeMargin - radius)
        let clampedX = min(max(point.x, minX), maxX)
        let clampedPosY = clampedY(
            point.y,
            containerHeight: containerSize.height,
            safeMargins: safeMargins,
            bottomInset: bottomInset
        )
        return CGPoint(x: clampedX, y: clampedPosY)
    }

    static func snap(
        center: CGPoint,
        containerSize: CGSize,
        safeMargins: SafeMargins,
        bottomInset: CGFloat,
        isRTL: Bool
    ) -> BubblePosition {
        let minX = safeMargins.left + edgeMargin + radius
        let maxX = max(minX, containerSize.width - safeMargins.right - edgeMargin - radius)
        let isLeftHalf = abs(center.x - minX) <= abs(center.x - maxX)
        let edge: BubbleEdge = if isRTL {
            isLeftHalf ? .trailing : .leading
        } else {
            isLeftHalf ? .leading : .trailing
        }
        let clampedPosY = clampedY(
            center.y,
            containerHeight: containerSize.height,
            safeMargins: safeMargins,
            bottomInset: bottomInset
        )
        let fraction = containerSize.height > 0 ? Double(clampedPosY / containerSize.height) : 0.55
        return BubblePosition(edge: edge, verticalFraction: min(max(fraction, 0), 1))
    }

    static func snappedX(
        for edge: BubbleEdge,
        containerWidth: CGFloat,
        safeMargins: SafeMargins,
        isRTL: Bool
    ) -> CGFloat {
        let isPhysicalLeft = isRTL ? (edge == .trailing) : (edge == .leading)
        let minX = safeMargins.left + edgeMargin + radius
        let maxX = max(minX, containerWidth - safeMargins.right - edgeMargin - radius)
        return isPhysicalLeft ? minX : maxX
    }

    static func clampedY(
        _ rawY: CGFloat,
        containerHeight: CGFloat,
        safeMargins: SafeMargins,
        bottomInset: CGFloat
    ) -> CGFloat {
        let minY = safeMargins.top + topMargin + radius
        let maxY = max(minY, containerHeight - safeMargins.bottom - bottomInset - radius)
        return min(max(rawY, minY), maxY)
    }

    /// Converts a logical (leading-to-trailing) x into a physical window x.
    /// A right-to-left layout mirrors the bubble on the screen.
    static func physicalX(_ logicalX: CGFloat, containerWidth: CGFloat, isRTL: Bool) -> CGFloat {
        isRTL ? containerWidth - logicalX : logicalX
    }

    /// Converts a physical window x back into the logical space that `snap` uses.
    static func logicalX(_ physicalX: CGFloat, containerWidth: CGFloat, isRTL: Bool) -> CGFloat {
        isRTL ? containerWidth - physicalX : physicalX
    }
}
