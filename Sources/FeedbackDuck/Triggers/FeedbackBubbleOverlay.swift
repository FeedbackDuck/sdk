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

    /// True when movement should start dragging the bubble. A touch that already triggered
    /// a long-press recording ignores later finger shift as the user lifts.
    static func shouldStartDrag(_ translation: CGSize, didFireLongPress: Bool) -> Bool {
        !didFireLongPress && isDrag(translation)
    }
}

/// Pure touch state machine for the floating bubble. Keeps tap, drag, long-press,
/// and system-alert cancellation race-free regardless of SwiftUI callback ordering.
struct FeedbackBubbleTouchState: Equatable {
    private(set) var touchActive = false
    private(set) var isDragging = false
    private(set) var didFireLongPress = false

    enum ChangeAction: Equatable { case none, startLongPress, beginDrag, continueDrag }
    enum EndAction: Equatable { case none, tap, finishDrag }

    /// Processes a touch/move event and returns the side effect to run.
    mutating func handleChanged(translation: CGSize, canStartRecording: Bool) -> ChangeAction {
        var startedLongPress = false
        if !touchActive {
            touchActive = true
            didFireLongPress = false
            startedLongPress = canStartRecording
        }
        guard FeedbackBubbleInteraction.shouldStartDrag(
            translation,
            didFireLongPress: didFireLongPress
        ) else {
            return startedLongPress ? .startLongPress : .none
        }
        if !isDragging {
            isDragging = true
            return .beginDrag
        }
        return .continueDrag
    }

    /// Marks that the hold timer fired. Returns false if the touch already dragged or ended.
    mutating func handleLongPressFired() -> Bool {
        guard touchActive, !isDragging, !didFireLongPress else { return false }
        didFireLongPress = true
        return true
    }

    /// Processes normal gesture end. If cancellation already cleared `touchActive`, returns `.none`.
    mutating func handleEnded() -> EndAction {
        guard touchActive else { return .none }
        let wasDragging = isDragging
        let hadLongPress = didFireLongPress
        touchActive = false
        isDragging = false
        didFireLongPress = false
        if wasDragging {
            return .finishDrag
        }
        return hadLongPress ? .none : .tap
    }

    /// Clears state when a system alert (such as ReplayKit consent) cancels a live gesture.
    /// Returns true when an active touch was aborted.
    mutating func handleCancelled() -> Bool {
        guard touchActive else { return false }
        touchActive = false
        isDragging = false
        didFireLongPress = false
        return true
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
    @State private var touchState = FeedbackBubbleTouchState()
    @State private var longPressTask: Task<Void, Never>?
    @GestureState private var isGestureActive = false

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
            let currentCenter = dragCenter ?? restedCenter
            let layoutCenter = CGPoint(
                x: BubbleGeometry.layoutX(
                    currentCenter.x,
                    containerWidth: proxy.size.width,
                    isRTL: isRTL
                ),
                y: currentCenter.y
            )

            // Keep hit-testing, gesture, and accessibility bounds on the 52 pt circle.
            // Placing `.position` first expands `.contentShape(Circle())` to a screen-wide circle.
            bubbleGlyph(palette: palette)
                .contentShape(Circle())
                .gesture(
                    dragGesture(
                        restedCenter: restedCenter,
                        containerSize: proxy.size,
                        safeMargins: safeMargins,
                        isRTL: isRTL
                    )
                )
                .position(layoutCenter)
                .onAppear {
                    reportBubbleFrame(center: currentCenter)
                }
                .onChange(of: currentCenter) { _, center in
                    // The pass-through window tests this rect on every touch. Keep it on the
                    // finger without triggering a second SwiftUI layout pass.
                    reportBubbleFrame(center: center)
                }
        }
        .ignoresSafeArea(.all)
        .onChange(of: isGestureActive) { _, active in
            guard !active else { return }
            resetCancelledGestureIfNeeded()
        }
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
        restedCenter: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins,
        isRTL: Bool
    ) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                handleDragChanged(
                    value,
                    restedCenter: restedCenter,
                    containerSize: containerSize,
                    safeMargins: safeMargins
                )
            }
            .onEnded { value in
                handleDragEnded(
                    value,
                    restedCenter: restedCenter,
                    containerSize: containerSize,
                    safeMargins: safeMargins,
                    isRTL: isRTL
                )
            }
    }

    private func handleDragChanged(
        _ value: DragGesture.Value,
        restedCenter: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins
    ) {
        let action = touchState.handleChanged(
            translation: value.translation,
            canStartRecording: canStartRecording && onRecord != nil
        )
        switch action {
        case .none:
            return
        case .startLongPress:
            scheduleLongPress()
            return
        case .beginDrag:
            cancelLongPress()
        case .continueDrag:
            break
        }
        // 1:1 tracking in physical window coordinates: no easing or animation while dragging.
        dragCenter = BubbleGeometry.clampedDragCenter(
            CGPoint(
                x: restedCenter.x + value.translation.width,
                y: restedCenter.y + value.translation.height
            ),
            containerSize: containerSize,
            safeMargins: safeMargins,
            bottomInset: bottomInset
        )
    }

    private func handleDragEnded(
        _ value: DragGesture.Value,
        restedCenter: CGPoint,
        containerSize: CGSize,
        safeMargins: BubbleGeometry.SafeMargins,
        isRTL: Bool
    ) {
        cancelLongPress()
        switch touchState.handleEnded() {
        case .none:
            return
        case .tap:
            onTap()
            return
        case .finishDrag:
            break
        }
        let proposed = CGPoint(
            x: restedCenter.x + value.translation.width,
            y: restedCenter.y + value.translation.height
        )
        let next = BubbleGeometry.snap(
            center: proposed,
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
            guard !Task.isCancelled, touchState.handleLongPressFired() else { return }
            onRecord?()
        }
    }

    private func cancelLongPress() {
        longPressTask?.cancel()
        longPressTask = nil
    }

    /// SwiftUI cancels DragGesture without calling `.onEnded` when a system alert (such as
    /// ReplayKit consent) interrupts a live touch. Clear touch state so the next hold works.
    private func resetCancelledGestureIfNeeded() {
        cancelLongPress()
        guard touchState.handleCancelled() else { return }
        // A gesture cancelled mid-drag returns to the last saved edge without overwriting it.
        if dragCenter != nil {
            dragCenter = nil
        }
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

@MainActor
extension FeedbackBubbleOverlay {
    init(
        runtime: FeedbackDuckRuntime,
        onBubbleFrameChange: ((CGRect) -> Void)? = nil
    ) {
        self.init(
            theme: runtime.config.theme,
            bottomInset: runtime.config.bubbleBottomInset,
            preferences: runtime.preferences,
            label: runtime.strings.string(for: "feedback.bubble.label"),
            onTap: {
                FeedbackDuck.present(trigger: .bubble)
            },
            canStartRecording: runtime.canStartVideoFromBubble,
            recordLabel: runtime.strings.string(for: "feedback.video.record"),
            onRecord: {
                runtime.startVideoRecording(source: .bubble)
            },
            onBubbleFrameChange: onBubbleFrameChange
        )
    }
}
