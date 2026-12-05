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

    private static let expectedStringKeys = [
        "feedback.row.title",
        "feedback.row.detail",
        "feedback.form.lead",
        "feedback.type.bug",
        "feedback.type.idea",
        "feedback.type.other",
        "feedback.form.title",
        "feedback.form.title_required",
        "feedback.form.title.placeholder",
        "feedback.form.message",
        "feedback.form.message.placeholder",
        "feedback.form.email",
        "feedback.form.email_required",
        "feedback.form.email.placeholder",
        "feedback.form.screenshot",
        "feedback.form.screenshot.detail",
        "feedback.form.screenshot.markup",
        "feedback.form.preview",
        "feedback.form.error.message_empty",
        "feedback.form.error.message_invalid",
        "feedback.form.error.message_too_long",
        "feedback.form.error.title_invalid",
        "feedback.form.error.title_too_long",
        "feedback.form.error.email_invalid",
        "feedback.form.error.required",
        "feedback.form.error.screenshot_invalid",
        "feedback.form.error.too_large",
        "feedback.editor.title",
        "feedback.editor.pen",
        "feedback.editor.box",
        "feedback.editor.hide",
        "feedback.editor.undo",
        "feedback.editor.hint",
        "feedback.editor.canvas",
        "feedback.footer.brand",
        "feedback.issue.field",
        "feedback.issue.value",
        "feedback.preview.github_link",
        "feedback.preview.github_note",
        "feedback.preview.title",
        "feedback.preview.lead",
        "feedback.preview.also_sent",
        "feedback.preview.os",
        "feedback.preview.app_version",
        "feedback.preview.language",
        "feedback.preview.screenshot",
        "feedback.preview.private",
        "feedback.preview.private_screenshot",
        "feedback.preview.public",
        "feedback.preview.send",
        "feedback.draft.waiting",
        "feedback.draft.not_sent",
        "feedback.draft.sendNow",
        "feedback.draft.discard",
        "feedback.settings.shake",
        "feedback.settings.shake.detail",
        "feedback.settings.bubble",
        "feedback.settings.bubble.detail",
        "feedback.bubble.label",
        "feedback.common.done",
        "feedback.common.close",
        "feedback.common.back",
        "feedback.status.delivered.title",
        "feedback.status.delivered.body",
        "feedback.status.retry.title",
        "feedback.status.retry.body",
        "feedback.status.retry.body_unsaved",
        "feedback.status.rejected.title",
        "feedback.status.rejected.body",
        "feedback.status.tooLarge.title",
        "feedback.status.tooLarge.body",
        "feedback.status.disabled.title",
        "feedback.status.disabled.body",
        "feedback.status.unexpected.title",
        "feedback.status.unexpected.body",
        "feedback.status.edit",
        // swiftlint:disable:next trailing_comma
        "feedback.result.view_on_github",
    ]

    @Test("All API.md string keys exist in Localizable.xcstrings and overrides apply")
    func stringCatalogAndOverrides() {
        let strings = FeedbackDuckStrings(
            appName: "Demo",
            overrides: ["feedback.row.title": "Send note to {app}"]
        )

        for key in Self.expectedStringKeys {
            let bundled = Bundle.module.localizedString(forKey: key, value: "__MISSING__", table: nil)
            #expect(bundled != "__MISSING__", "Missing Localizable.xcstrings entry for \(key)")
        }

        #expect(strings.string(for: "feedback.row.title") == "Send note to Demo")
        #expect(strings.string(for: "feedback.type.bug") == "Bug")
        #expect(
            strings.string(for: "feedback.preview.private")
                == "Only the Demo team sees this. No photos, files, or other app data are sent."
        )
        #expect(
            strings.string(for: "feedback.preview.private_screenshot")
                == "Only the Demo team sees this. The screenshot is kept for 180 days."
        )
        #expect(
            strings.string(for: "feedback.form.error.screenshot_invalid")
                == "Remove the screenshot and try again."
        )
        #expect(
            strings.string(for: "feedback.draft.not_sent", replacements: ["{title}": "Crash"])
                == "\"Crash\". Not sent yet."
        )
    }
}
