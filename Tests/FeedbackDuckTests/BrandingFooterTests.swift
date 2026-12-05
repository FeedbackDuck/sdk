import CoreGraphics
@testable import FeedbackDuck
import Foundation
import SwiftUI
import Testing

@Suite("Branding & Footer")
struct BrandingFooterTests {
    @Test("Config branding defaults to true and string resolves with override support")
    func brandingDefaultAndStringResolution() {
        let config = FeedbackDuckConfig(appId: "demo-ios", appName: "Demo", endpoint: TestSupport.endpoint)
        #expect(config.branding)

        let defaults = FeedbackDuckStrings(appName: "Demo")
        #expect(defaults.string(for: "feedback.footer.brand") == "Sent with Feedback Duck")

        let overridden = FeedbackDuckStrings(
            appName: "Demo",
            overrides: ["feedback.footer.brand": "Powered by {app}"]
        )
        #expect(overridden.string(for: "feedback.footer.brand") == "Powered by Demo")
    }

    @MainActor
    @Test("FeedbackDuckMark renders body with even-odd eye and wing cutouts")
    func markRendersEvenOddCutouts() throws {
        let view = FeedbackDuckMark()
            .fill(Color.black, style: FillStyle(eoFill: true))
            .frame(width: 256, height: 256)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.0
        let cgImage = try #require(renderer.cgImage)
        #expect(cgImage.width == 256)
        #expect(cgImage.height == 256)

        let data = try #require(cgImage.dataProvider?.data)
        let bytes = try #require(CFDataGetBytePtr(data))
        let bytesPerRow = cgImage.bytesPerRow
        let bytesPerPixel = cgImage.bitsPerPixel / 8

        func alphaAt(col: Int, row: Int) -> UInt8 {
            bytes[row * bytesPerRow + col * bytesPerPixel + (bytesPerPixel - 1)]
        }

        // Body interior near center (280, 260 in 512 -> 140, 130 in 256) is filled.
        #expect(alphaAt(col: 140, row: 130) > 200)
        // Bill interior (420, 145 in 512 -> 210, 72 in 256) is filled.
        #expect(alphaAt(col: 210, row: 72) > 200)
        // Eye cutout center (292, 126 in 512 -> 146, 63 in 256) is transparent.
        #expect(alphaAt(col: 146, row: 63) < 20)
        // Wing cutout interior (192, 308 in 512 -> 96, 154 in 256) is transparent.
        #expect(alphaAt(col: 96, row: 154) < 20)
        // Outside top-left corner (10, 10) is transparent.
        #expect(alphaAt(col: 10, row: 10) < 20)
    }

    @MainActor
    @Test("BrandingFooterView applies theme body font family at 13 pt relative to footnote")
    func brandingFooterUsesThemeBodyFontParity() {
        let customTheme = FeedbackDuckTheme(bodyFontFamily: "Georgia")
        #expect(customTheme.bodyFont == .custom("Georgia", size: 16, relativeTo: .callout))

        let customFooter = BrandingFooterView(
            text: "Sent with Feedback Duck",
            theme: customTheme,
            mutedColor: .gray
        )
        #expect(customFooter.footerFont == .custom("Georgia", size: 13, relativeTo: .footnote))

        let explicitBodyTheme = FeedbackDuckTheme(bodyFont: .subheadline)
        let explicitFooter = BrandingFooterView(
            text: "Sent with Feedback Duck",
            theme: explicitBodyTheme,
            mutedColor: .gray
        )
        #expect(explicitFooter.footerFont == .subheadline)

        let defaultFooter = BrandingFooterView(
            text: "Sent with Feedback Duck",
            theme: .default,
            mutedColor: .gray
        )
        #expect(defaultFooter.footerFont == .system(size: 13))
    }

    @MainActor
    @Test("Bubble uses FeedbackDuckMark sized to ~30 pt and optically centered in LTR and RTL")
    func bubbleUsesDuckMarkAndCentersOptically() throws {
        let rawPath = FeedbackDuckMark().path(in: CGRect(x: 0, y: 0, width: 512, height: 512))
        #expect(!rawPath.isEmpty)
        let bounds = rawPath.boundingRect
        #expect(abs(bounds.width - 420) < 1.0)
        #expect(bounds.midX > 256)
        #expect(bounds.midY < 256)
        #expect(abs(BubbleGeometry.markBoxSize * (bounds.width / 512) - 30) < 0.2)
        #expect(BubbleGeometry.markOpticalOffset.x < 0)
        #expect(BubbleGeometry.markOpticalOffset.y > 0)

        let ltrBytes = try renderBubbleBytes(palette: .defaultLight, direction: .leftToRight)
        let rtlBytes = try renderBubbleBytes(palette: .defaultLight, direction: .rightToLeft)
        #expect(ltrBytes == rtlBytes)

        let center = 78 * 156 * 4 + 78 * 4
        #expect(ltrBytes[center] > 240 && ltrBytes[center + 1] > 240 && ltrBytes[center + 2] > 240)
        let ring = 12 * 156 * 4 + 78 * 4
        #expect(abs(Int(ltrBytes[ring]) - 0x49) <= 4 && abs(Int(ltrBytes[ring + 1]) - 0x54) <= 4)
    }

    @MainActor
    private func renderBubbleBytes(
        palette: FeedbackDuckPalette,
        direction: LayoutDirection
    ) throws -> [UInt8] {
        let view = FeedbackBubbleGlyph(palette: palette)
            .environment(\.layoutDirection, direction)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3.0
        let cgImage = try #require(renderer.cgImage)
        #expect(cgImage.width == 156 && cgImage.height == 156)
        let data = try #require(cgImage.dataProvider?.data)
        var bytes = [UInt8](repeating: 0, count: CFDataGetLength(data))
        CFDataGetBytes(data, CFRange(location: 0, length: bytes.count), &bytes)
        return bytes
    }
}
