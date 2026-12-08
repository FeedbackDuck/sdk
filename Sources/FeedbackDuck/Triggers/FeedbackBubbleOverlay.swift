import SwiftUI

/// Interaction rules for the floating bubble: a tap opens the form, a drag moves
/// the bubble, and a still long-press starts a screen recording when the host allows it.
enum FeedbackBubbleInteraction {
    /// Movement that cancels the tap and the long-press timer.
    static let dragThreshold: CGFloat = 6
    /// Time the user holds the bubble without movement to start a recording.
    static let longPressDuration: TimeInterval = 0.6

    /// True once the finger moved far enough to count as a drag.
    static func isDrag(_ translation: CGSize) -> Bool {
        hypot(translation.width, translation.height) >= dragThreshold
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
    var canStartRecording = false
    var recordLabel: String?
    var onRecord: (() -> Void)?
    var onBubbleFrameChange: ((CGRect) -> Void)?

    @State private var savedPosition: BubblePosition
    /// Window-space center while the finger moves the bubble. Nil at rest.
    @State private var dragCenter: CGPoint?
    @State private var isDragging = false
    /// True from the first change of one touch until it ends. Starts one long-press timer.
    @State private var touchActive = false
    @State private var didFireLongPress = false
    @State private var longPressTask: Task<Void, Never>?

    init(
        theme: FeedbackDuckTheme,
        bottomInset: CGFloat,
        preferences: FeedbackDuckPreferences,
        label: String,
        onTap: @escaping () -> Void,
        canStartRecording: Bool = false,
        recordLabel: String? = nil,
        onRecord: (() -> Void)? = nil,
        onBubbleFrameChange: ((CGRect) -> Void)? = nil
    ) {
        self.theme = theme
        self.bottomInset = bottomInset
        self.preferences = preferences
        self.label = label
        self.onTap = onTap
        self.canStartRecording = canStartRecording
        self.recordLabel = recordLabel
        self.onRecord = onRecord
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
            let physicalRested = CGPoint(
                x: BubbleGeometry.physicalX(
                    restedCenter.x,
                    containerWidth: proxy.size.width,
                    isRTL: isRTL
                ),
                y: restedCenter.y
            )
            let physicalCenter = dragCenter ?? physicalRested

            bubbleGlyph(palette: palette)
                .position(physicalCenter)
                .contentShape(Circle())
                .gesture(
                    dragGesture(
                        physicalRested: physicalRested,
                        containerSize: proxy.size,
                        safeMargins: safeMargins,
                        isRTL: isRTL
                    )
                )
                .onAppear {
                    reportBubbleFrame(center: physicalCenter)
                }
                .onChange(of: physicalCenter) { _, center in
                    // The pass-through window tests this rect on every touch. Keep it on the
                    // finger without triggering a second SwiftUI layout pass.
                    reportBubbleFrame(center: center)
                }
        }
        .ignoresSafeArea(.all)
        .onDisappear {
            cancelLongPress()
            onBubbleFrameChange?(.zero)
        }
    }

    @ViewBuilder
    private func bubbleGlyph(palette: FeedbackDuckPalette) -> some View {
        let base = FeedbackBubbleGlyph(palette: palette)
            .frame(width: BubbleGeometry.diameter, height: BubbleGeometry.diameter)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap() }
            .accessibilityIdentifier("feedback.bubble")

        if canStartRecording, let recordLabel, let onRecord {
            base.accessibilityAction(named: Text(recordLabel), onRecord)
        } else {
            base
        }
    }

    private func dragGesture(
        physicalRested: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins,
        isRTL: Bool
    ) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                handleDragChanged(
                    value,
                    physicalRested: physicalRested,
                    containerSize: containerSize,
                    safeMargins: safeMargins
                )
            }
            .onEnded { value in
                handleDragEnded(
                    value,
                    physicalRested: physicalRested,
                    containerSize: containerSize,
                    safeMargins: safeMargins,
                    isRTL: isRTL
                )
            }
    }

    private func handleDragChanged(
        _ value: DragGesture.Value,
        physicalRested: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins
    ) {
        if !touchActive {
            touchActive = true
            didFireLongPress = false
            scheduleLongPress()
        }
        guard FeedbackBubbleInteraction.isDrag(value.translation) else { return }
        if !isDragging {
            isDragging = true
            cancelLongPress()
        }
        // 1:1 tracking: no clamp easing and no animation while the finger is down.
        dragCenter = BubbleGeometry.clampedDragCenter(
            CGPoint(
                x: physicalRested.x + value.translation.width,
                y: physicalRested.y + value.translation.height
            ),
            containerSize: containerSize,
            safeMargins: safeMargins,
            bottomInset: bottomInset
        )
    }

    private func handleDragEnded(
        _ value: DragGesture.Value,
        physicalRested: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins,
        isRTL: Bool
    ) {
        cancelLongPress()
        defer {
            touchActive = false
            isDragging = false
        }
        guard isDragging else {
            if !didFireLongPress {
                onTap()
            }
            return
        }
        // Convert the physical drag back to the logical space that `snap` uses,
        // so RTL mirrors the movement instead of inverting it.
        let physical = CGPoint(
            x: physicalRested.x + value.translation.width,
            y: physicalRested.y + value.translation.height
        )
        let logical = CGPoint(
            x: BubbleGeometry.logicalX(
                physical.x,
                containerWidth: containerSize.width,
                isRTL: isRTL
            ),
            y: physical.y
        )
        let next = BubbleGeometry.snap(
            center: logical,
            containerSize: containerSize,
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

    private func scheduleLongPress() {
        guard canStartRecording, onRecord != nil, longPressTask == nil else { return }
        longPressTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(FeedbackBubbleInteraction.longPressDuration))
            longPressTask = nil
            guard !Task.isCancelled, !isDragging else { return }
            didFireLongPress = true
            onRecord?()
        }
    }

    private func cancelLongPress() {
        longPressTask?.cancel()
        longPressTask = nil
    }

    private func reportBubbleFrame(center: CGPoint) {
        guard let onBubbleFrameChange else { return }
        onBubbleFrameChange(
            CGRect(
                x: center.x - BubbleGeometry.radius,
                y: center.y - BubbleGeometry.radius,
                width: BubbleGeometry.diameter,
                height: BubbleGeometry.diameter
            )
        )
    }
}
