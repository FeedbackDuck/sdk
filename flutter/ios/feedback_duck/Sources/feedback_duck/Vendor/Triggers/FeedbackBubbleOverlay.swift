import SwiftUI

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
}

/// Visual circle and Feedback Duck mark for the 52 pt floating bubble.
struct FeedbackBubbleGlyph: View {
    let palette: FeedbackDuckPalette

    var body: some View {
        Circle()
            .fill(palette.accent)
            .frame(width: BubbleGeometry.diameter, height: BubbleGeometry.diameter)
            .overlay(
                Circle()
                    .strokeBorder(palette.line, lineWidth: 1)
            )
            .overlay(
                FeedbackDuckMark()
                    .fill(palette.onAccent, style: FillStyle(eoFill: true))
                    .frame(width: BubbleGeometry.markBoxSize, height: BubbleGeometry.markBoxSize)
                    .offset(
                        x: BubbleGeometry.markOpticalOffset.x,
                        y: BubbleGeometry.markOpticalOffset.y
                    )
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityHidden(true)
            )
    }
}

struct FeedbackBubbleOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection

    let theme: FeedbackDuckTheme
    let bottomInset: CGFloat
    let preferences: FeedbackDuckPreferences
    let label: String
    let onTap: () -> Void
    var onBubbleFrameChange: ((CGRect) -> Void)?

    @State private var savedPosition: BubblePosition
    @State private var dragCenter: CGPoint?

    init(
        theme: FeedbackDuckTheme,
        bottomInset: CGFloat,
        preferences: FeedbackDuckPreferences,
        label: String,
        onTap: @escaping () -> Void,
        onBubbleFrameChange: ((CGRect) -> Void)? = nil
    ) {
        self.theme = theme
        self.bottomInset = bottomInset
        self.preferences = preferences
        self.label = label
        self.onTap = onTap
        self.onBubbleFrameChange = onBubbleFrameChange
        _savedPosition = State(initialValue: preferences.bubblePosition())
    }

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let isRTL = layoutDirection == .rightToLeft

        GeometryReader { proxy in
            let safeMargins = BubbleGeometry.SafeMargins(
                top: proxy.safeAreaInsets.top,
                left: isRTL ? proxy.safeAreaInsets.trailing : proxy.safeAreaInsets.leading,
                bottom: proxy.safeAreaInsets.bottom,
                right: isRTL ? proxy.safeAreaInsets.leading : proxy.safeAreaInsets.trailing
            )
            let restedCenter = BubbleGeometry.center(
                for: savedPosition,
                containerSize: proxy.size,
                safeMargins: safeMargins,
                bottomInset: bottomInset,
                isRTL: isRTL
            )
            let currentCenter = dragCenter ?? restedCenter
            let layoutCenter = CGPoint(
                x: isRTL ? (proxy.size.width - currentCenter.x) : currentCenter.x,
                y: currentCenter.y
            )

            Button(action: onTap) {
                FeedbackBubbleGlyph(palette: palette)
                    .background(
                        GeometryReader { bubbleProxy in
                            Color.clear
                                .onAppear {
                                    onBubbleFrameChange?(bubbleProxy.frame(in: .global))
                                }
                                .onChange(of: bubbleProxy.frame(in: .global)) { _, frame in
                                    onBubbleFrameChange?(frame)
                                }
                        }
                    )
            }
            .buttonStyle(.plain)
            .position(layoutCenter)
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { value in
                        let proposed = CGPoint(
                            x: restedCenter.x + value.translation.width,
                            y: restedCenter.y + value.translation.height
                        )
                        dragCenter = BubbleGeometry.clampedDragCenter(
                            proposed,
                            containerSize: proxy.size,
                            safeMargins: safeMargins,
                            bottomInset: bottomInset
                        )
                    }
                    .onEnded { value in
                        let proposed = CGPoint(
                            x: restedCenter.x + value.translation.width,
                            y: restedCenter.y + value.translation.height
                        )
                        let next = BubbleGeometry.snap(
                            center: proposed,
                            containerSize: proxy.size,
                            safeMargins: safeMargins,
                            bottomInset: bottomInset,
                            isRTL: isRTL
                        )
                        withAnimation(.snappy(duration: 0.22)) {
                            savedPosition = next
                            dragCenter = nil
                        }
                        preferences.setBubblePosition(next)
                    }
            )
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("feedback.bubble")
        }
        .ignoresSafeArea(.all)
    }
}
