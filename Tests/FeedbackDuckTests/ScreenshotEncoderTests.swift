import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Screenshot Encoder & Wire Cap")
struct ScreenshotEncoderTests {
    private static let fixedDiagnostics = FeedbackDiagnostics(
        platform: "ios",
        osVersion: "27.2",
        appVersion: "1.2.0",
        build: "42",
        locale: "en-US"
    )

    @Test("Encoder keeps noisy 1600x3200 bitmap within 460800 bytes and strips EXIF")
    func encoderSizeAndNoAPP1Exif() async throws {
        let noisy = try #require(Self.makeNoisyCGImage(width: 1600, height: 3200))
        let burned = try #require(await FeedbackDuckScreenshotEncoder.burnAndEncode(cgImage: noisy, marks: []))

        #expect(!burned.jpegData.isEmpty)
        #expect(burned.jpegData.count <= FeedbackDuckContract.maximumScreenshotBytes)
        #expect(burned.cgImage.width <= Int(FeedbackDuckScreenshotEncoder.maxLongSidePx))
        #expect(burned.cgImage.height <= Int(FeedbackDuckScreenshotEncoder.maxLongSidePx))

        let bytes = [UInt8](burned.jpegData)
        #expect(bytes.count >= 3)
        #expect(bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF)
        #expect(!ScreenshotMetadataAndHideTests.containsMetadataSegmentOrTrailingBytes(bytes))
        #expect(UIImage(data: burned.jpegData) != nil)
    }

    @Test("Hide mark burns solid black pixels and ignores small rects under 8x8")
    func hideMarkBurnsBlackPixels() async throws {
        let solidWhite = try #require(Self.makeSolidCGImage(width: 400, height: 800, red: 255, green: 255, blue: 255))
        let hideRect = CGRect(x: 100, y: 200, width: 120, height: 80)

        #expect(FeedbackDuckScreenshotEncoder.normalizedRect(
            from: CGPoint(x: 10, y: 10),
            to: CGPoint(x: 17, y: 40)
        ) == nil)

        let marks: [ScreenshotMark] = [
            .hide(rect: hideRect),
            .box(rect: CGRect(x: 20, y: 20, width: 80, height: 40)),
            // swiftlint:disable:next trailing_comma
            .pen(points: [CGPoint(x: 30, y: 500), CGPoint(x: 200, y: 500)]),
        ]
        let burned = try #require(await FeedbackDuckScreenshotEncoder.burnAndEncode(cgImage: solidWhite, marks: marks))
        let decodedImage = try #require(UIImage(data: burned.jpegData)?.cgImage)

        let insidePixel = try #require(Self.pixelRGB(in: decodedImage, pixelX: 160, pixelY: 240))
        #expect(insidePixel.red < 15 && insidePixel.green < 15 && insidePixel.blue < 15)

        let outsidePixel = try #require(Self.pixelRGB(in: decodedImage, pixelX: 300, pixelY: 700))
        #expect(outsidePixel.red > 235 && outsidePixel.green > 235 && outsidePixel.blue > 235)
    }

    @Test("A screenshot uploads to R2 and the report JSON stays under 16384 bytes")
    func screenshotUploadAndBodyCap() async throws {
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 201, body: TestSupport.uploadsBody(["screenshot"])),
            FakeTransport.http(status: 200),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)
        let screenshot = Data(repeating: 0xAB, count: 400_000)
        let report = try FeedbackReport.make(
            appId: "demo-ios",
            type: .bug,
            title: nil,
            message: String(repeating: "a", count: 5000),
            email: nil,
            isPublicRepo: false,
            screenshotData: screenshot,
            diagnostics: Self.fixedDiagnostics,
            installId: "AAAAAAAAAAAAAAAAAAAAAA"
        )
        #expect(report.encodedSize() <= FeedbackDuckContract.maximumBodyBytes)
        #expect(await client.send(report).isDelivered)

        let requests = transport.recordedRequests()
        #expect(requests.count == 3)
        #expect(requests[0].url?.path == "/v2/uploads")
        #expect(requests[0].timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        #expect(requests[1].method == "PUT")
        #expect(requests[1].timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        #expect(requests[1].body == screenshot)
        #expect(requests[1].headers["content-length"] == nil)
        #expect(requests[2].url?.path == "/v2/feedback")
        #expect(requests[2].timeoutInterval == FeedbackDuckContract.defaultTimeout)
        let reportJSON = try TestSupport.json(requests[2].body)
        #expect(reportJSON["screenshot"] == nil)
        #expect(TestSupport.media(in: reportJSON)?["screenshot"] == TestSupport.uploadID("screenshot"))
    }

    @Test("An audio upload uses the media timeout and a text report sends one JSON POST")
    func audioUploadAndTextOnlyReport() async throws {
        let transport = FakeTransport(responses: [
            FakeTransport.http(status: 201, body: TestSupport.uploadsBody(["audio"])),
            FakeTransport.http(status: 200),
            FakeTransport.http(status: 201, body: "{}"),
            // swiftlint:disable:next trailing_comma
            FakeTransport.http(status: 201, body: "{}"),
        ])
        let client = FeedbackDuckClient(transport: transport, endpoint: TestSupport.endpoint)

        let voiceReport = try FeedbackReport.make(
            appId: "demo-ios",
            type: .bug,
            title: nil,
            message: "",
            email: nil,
            voiceNote: VoiceNote(m4aData: Data(repeating: 0xCD, count: 1024), durationMs: 3000, dictated: false),
            diagnostics: Self.fixedDiagnostics,
            installId: "AAAAAAAAAAAAAAAAAAAAAA"
        )
        #expect(await client.send(voiceReport).isDelivered)

        let plainReport = try FeedbackReport.make(
            appId: "demo-ios",
            type: .bug,
            title: nil,
            message: "No screenshot",
            email: nil,
            screenshotData: nil,
            diagnostics: Self.fixedDiagnostics,
            installId: "AAAAAAAAAAAAAAAAAAAAAA"
        )
        #expect(await client.send(plainReport).isDelivered)

        let requests = transport.recordedRequests()
        #expect(requests.count == 4)
        #expect(requests[1].timeoutInterval == FeedbackDuckContract.mediaUploadTimeout)
        #expect(requests[1].body?.count == 1024)
        #expect(requests[3].timeoutInterval == FeedbackDuckContract.defaultTimeout)
        #expect(requests[3].contentType == "application/json")
        let plainJSON = try TestSupport.json(requests[3].body)
        #expect(plainJSON["media"] == nil)
    }

    @Test("Oversized report JSON returns tooLarge even with media attached")
    func oversizedTextBodyReturnsTooLarge() async {
        let client = FeedbackDuckClient(transport: FakeTransport(responses: []), endpoint: TestSupport.endpoint)
        let oversizedText = FeedbackReport(
            appId: "demo-ios",
            reportId: "3f6c2a9e-8d1b-4c7a-9e2f-1a2b3c4d5e6f",
            installId: "AAAAAAAAAAAAAAAAAAAAAA",
            type: .bug,
            title: nil,
            message: String(repeating: "😀", count: 5000),
            email: nil,
            screenshotData: Data([1, 2, 3]),
            diagnostics: Self.fixedDiagnostics
        )
        #expect(await client.send(oversizedText) == .tooLarge)
    }

    @Test("PrivacyInfo.xcprivacy declares PhotosorVideos")
    func privacyManifestDeclaresPhotos() throws {
        let testDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let manifestURL = testDir
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("..", isDirectory: true)
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("FeedbackDuck", isDirectory: true)
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("PrivacyInfo.xcprivacy", isDirectory: false)
        let data = try Data(contentsOf: manifestURL)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        let collected = try #require(plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let hasPhotos = collected.contains { entry in
            (entry["NSPrivacyCollectedDataType"] as? String) == "NSPrivacyCollectedDataTypePhotosorVideos"
        }
        #expect(hasPhotos)
    }

    // MARK: - Helpers

    struct RGBSample {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
    }

    static func makeSolidCGImage(
        width: Int,
        height: Int,
        red: UInt8,
        green: UInt8,
        blue: UInt8
    ) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: height * bytesPerRow)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            pixels[idx] = red
            pixels[idx + 1] = green
            pixels[idx + 2] = blue
            pixels[idx + 3] = 255
        }
        return makeCGImage(from: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    private static func makeNoisyCGImage(width: Int, height: Int) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 255, count: height * bytesPerRow)
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            pixels[idx] = UInt8(truncatingIfNeeded: state >> 56)
            pixels[idx + 1] = UInt8(truncatingIfNeeded: state >> 48)
            pixels[idx + 2] = UInt8(truncatingIfNeeded: state >> 40)
            pixels[idx + 3] = 255
        }
        return makeCGImage(from: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }

    private static func makeCGImage(
        from pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    static func pixelRGB(in cgImage: CGImage, pixelX: Int, pixelY: Int) -> RGBSample? {
        let width = cgImage.width
        let height = cgImage.height
        guard pixelX >= 0, pixelX < width, pixelY >= 0, pixelY < height else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &bytes,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: -pixelX, y: -(height - 1 - pixelY), width: width, height: height))
        return RGBSample(red: bytes[0], green: bytes[1], blue: bytes[2])
    }
}
