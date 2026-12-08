import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing

@Suite("Bubble Snap & String Catalog")
struct BubbleAndStringsTests {
    @Test("Bubble starts at trailing edge at 55% height in LTR and RTL")
    func bubbleDefaultPosition() {
        let size = CGSize(width: 400, height: 800)
        let margins = BubbleGeometry.SafeMargins(top: 50, left: 0, bottom: 34, right: 0)

        let ltrCenter = BubbleGeometry.center(
            for: .default,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: false
        )
        #expect(abs(ltrCenter.x - 362) < 0.001)
        #expect(abs(ltrCenter.y - 440) < 0.001)

        let rtlCenter = BubbleGeometry.center(
            for: .default,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(abs(rtlCenter.x - 38) < 0.001)
        #expect(abs(rtlCenter.y - 440) < 0.001)
    }

    @Test("Bubble snaps to nearest side edge and clamps to safe bounds and bottom inset")
    func bubbleSnapAndClamp() {
        let size = CGSize(width: 390, height: 844)
        let margins = BubbleGeometry.SafeMargins(top: 59, left: 0, bottom: 34, right: 0)

        let snappedTopLeft = BubbleGeometry.snap(
            center: CGPoint(x: 120, y: 10),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: false
        )
        #expect(snappedTopLeft.edge == .leading)
        let restoredTopLeft = BubbleGeometry.center(
            for: snappedTopLeft,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: false
        )
        #expect(abs(restoredTopLeft.x - 38) < 0.001)
        #expect(abs(restoredTopLeft.y - 97) < 0.001)

        let snappedBottomRight = BubbleGeometry.snap(
            center: CGPoint(x: 310, y: 830),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: false
        )
        #expect(snappedBottomRight.edge == .trailing)
        let restoredBottomRight = BubbleGeometry.center(
            for: snappedBottomRight,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: false
        )
        #expect(abs(restoredBottomRight.x - 352) < 0.001)
        #expect(abs(restoredBottomRight.y - 684) < 0.001)
    }

    @Test("Bubble snap handles RTL edge mapping with all four side insets")
    func bubbleSnapRTL() {
        let size = CGSize(width: 390, height: 844)
        let margins = BubbleGeometry.SafeMargins(top: 59, left: 44, bottom: 34, right: 16)

        let rtlDefault = BubbleGeometry.center(
            for: .default,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(abs(rtlDefault.x - 82) < 0.001)
        #expect(abs(rtlDefault.y - (844 * 0.55)) < 0.001)

        let snappedLeft = BubbleGeometry.snap(
            center: CGPoint(x: 50, y: 400),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(snappedLeft.edge == .trailing)
        let restoredLeft = BubbleGeometry.center(
            for: snappedLeft,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(abs(restoredLeft.x - 82) < 0.001)

        let snappedRight = BubbleGeometry.snap(
            center: CGPoint(x: 350, y: 400),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(snappedRight.edge == .leading)
        let restoredRight = BubbleGeometry.center(
            for: snappedRight,
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100,
            isRTL: true
        )
        #expect(abs(restoredRight.x - 336) < 0.001)
    }

    @Test("Bubble clamped drag respects all four side insets")
    func bubbleClampedDragWithSideInsets() {
        let size = CGSize(width: 390, height: 844)
        let margins = BubbleGeometry.SafeMargins(top: 59, left: 44, bottom: 34, right: 16)

        let clampedLeft = BubbleGeometry.clampedDragCenter(
            CGPoint(x: 0, y: 0),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100
        )
        #expect(abs(clampedLeft.x - 82) < 0.001)
        #expect(abs(clampedLeft.y - 97) < 0.001)

        let clampedRight = BubbleGeometry.clampedDragCenter(
            CGPoint(x: 390, y: 900),
            containerSize: size,
            safeMargins: margins,
            bottomInset: 100
        )
        #expect(abs(clampedRight.x - 336) < 0.001)
        #expect(abs(clampedRight.y - 684) < 0.001)
    }

    @Test("Drag mirrors in RTL without inverting the finger movement")
    func bubbleDragMirrorsInRTL() {
        let width: CGFloat = 390
        let margins = BubbleGeometry.SafeMargins(top: 59, left: 0, bottom: 34, right: 0)
        // RTL trailing rests on the physical left edge (x = 38).
        let restedPhysical = BubbleGeometry.snappedX(
            for: .trailing,
            containerWidth: width,
            safeMargins: margins,
            isRTL: true
        )
        #expect(abs(restedPhysical - 38) < 0.001)

        // SwiftUI .position() flips logical x in RTL: physical 38 needs logical 352.
        let restedLayout = BubbleGeometry.layoutX(restedPhysical, containerWidth: width, isRTL: true)
        #expect(abs(restedLayout - (width - 38)) < 0.001)
        let ltrLayout = BubbleGeometry.layoutX(restedPhysical, containerWidth: width, isRTL: false)
        #expect(abs(ltrLayout - restedPhysical) < 0.001)

        // A finger dragging right by +40 pt increases physical x to 78 and shifts layout x by -40
        // so SwiftUI's RTL mirror places the rendered bubble 40 pt to the right.
        let movedPhysical = restedPhysical + 40
        let movedLayout = BubbleGeometry.layoutX(movedPhysical, containerWidth: width, isRTL: true)
        #expect(abs(movedPhysical - 78) < 0.001)
        #expect(abs(movedLayout - (restedLayout - 40)) < 0.001)
    }

    @Test("Preferences persist bubble position under feedbackDuck keys")
    func preferencesPersistence() throws {
        let suite = "com.eslamx.feedbackduck.tests.prefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = FeedbackDuckPreferences(defaults: defaults)
        #expect(prefs.bubblePosition() == .default)

        let updated = BubblePosition(edge: .leading, verticalFraction: 0.3)
        prefs.setBubblePosition(updated)

        #expect(defaults.string(forKey: "feedbackDuck.bubbleEdge") == "leading")
        #expect(defaults.double(forKey: "feedbackDuck.bubbleVerticalFraction") == 0.3)
        #expect(prefs.bubblePosition() == updated)
    }
}
