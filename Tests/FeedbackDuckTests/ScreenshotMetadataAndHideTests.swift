import CoreGraphics
@testable import FeedbackDuck
import Foundation
import Testing
import UIKit

@Suite("Screenshot Metadata Stripper, Ladder & Hide Precision")
struct ScreenshotMetadataAndHideTests {
    @Test("Metadata stripper drops EXIF+GPS, APP13, COM, inter-scan APPn, and trailing bytes")
    func metadataStripperStripsAllMetadataSegments() throws {
        let validScanData: [UInt8] = [0x11, 0xFF, 0x00, 0x22, 0xFF, 0xD0, 0x33]
        let app0Segment = Self.segment(marker: 0xE0, payload: Array("JFIF\0\u{01}\u{01}".utf8))
        let dqtSegment = Self.segment(marker: 0xDB, payload: [0x00, 0x01, 0x02, 0x03])
        let sof0Segment = Self.segment(marker: 0xC0, payload: [0x08, 0x00, 0x10, 0x00, 0x10, 0x01, 0x01, 0x11, 0x00])
        let dhtSegment = Self.segment(marker: 0xC4, payload: [0x00, 0x01])
        let driSegment = Self.segment(marker: 0xDD, payload: [0x00, 0x04])
        let sosHeader = Self.segment(marker: 0xDA, payload: [0x01, 0x01, 0x00, 0x00, 0x3F, 0x00])

        let exifWithGPS = Self.segment(
            marker: 0xE1,
            payload: Array("Exif\0\0MM\0*\0\0\0\u{08}GPS_LAT_LON".utf8)
        )
        let app13Segment = Self.segment(marker: 0xED, payload: Array("Photoshop 3.0".utf8))
        let comSegment = Self.segment(marker: 0xFE, payload: Array("secret-comment".utf8))
        let interScanApp2 = Self.segment(marker: 0xE2, payload: Array("ICC_PROFILE".utf8))

        let crafted = Data(
            [0xFF, 0xD8]
                + app0Segment + exifWithGPS + app13Segment + comSegment
                + dqtSegment + sof0Segment + dhtSegment + driSegment
                + sosHeader + validScanData
                + interScanApp2 + comSegment
                + sosHeader + [0x44, 0x55]
                + [0xFF, 0xD9]
                + Array("TRAILING_SECRET".utf8)
        )

        let stripped = try #require(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: crafted))
        let strippedBytes = [UInt8](stripped)
        #expect(!Self.containsMetadataSegmentOrTrailingBytes(strippedBytes))

        let expected = [0xFF, 0xD8]
            + app0Segment + dqtSegment + sof0Segment + dhtSegment + driSegment
            + sosHeader + validScanData + sosHeader + [0x44, 0x55]
            + [0xFF, 0xD9]
        #expect(strippedBytes == expected)
    }

    @Test("Metadata stripper fails closed on non-JPEG, missing markers, truncated segments, and missing EOI")
    func metadataStripperFailsClosed() {
        let sosHeader = Self.segment(marker: 0xDA, payload: [0x01, 0x01, 0x00, 0x00, 0x3F, 0x00])
        let validScanData: [UInt8] = [0x11, 0xFF, 0x00, 0x22]

        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: Data([0x89, 0x50, 0x4E, 0x47])) == nil)
        let missingMarker = Data([0xFF, 0xD8, 0x12, 0x34, 0xFF, 0xD9])
        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: missingMarker) == nil)
        let truncatedSegment: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x10, 0x01, 0x02]
        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: Data(truncatedSegment)) == nil)
        let badLength: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x01, 0xFF, 0xD9]
        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: Data(badLength)) == nil)
        var noEOI: [UInt8] = [0xFF, 0xD8] + sosHeader + validScanData
        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: Data(noEOI)) == nil)
        noEOI.append(0xFF)
        #expect(FeedbackDuckScreenshotEncoder.stripMetadata(fromJPEG: Data(noEOI)) == nil)
    }

    @Test("Encoder follows exact 1600/1200 quality ladder and fails when still over 460800 bytes")
    func encoderLadderExactStepsAndFailure() throws {
        let source = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 2400, height: 1200, red: 255, green: 255, blue: 255)
        )
        let minimalJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let oversizedJPEG = Data([0xFF, 0xD8])
            + Self.segment(marker: 0xDB, payload: [UInt8](repeating: 0x01, count: 460_810))
            + [0xFF, 0xD9]

        var recordedSteps: [(Int, CGFloat)] = []
        let failed = FeedbackDuckScreenshotEncoder.burnAndEncodeSync(cgImage: source, marks: []) { image, quality in
            recordedSteps.append((Int(max(image.size.width, image.size.height)), quality))
            return oversizedJPEG
        }
        #expect(failed == nil)
        let expectedSteps: [(Int, CGFloat)] = [
            (1600, 0.75),
            (1600, 0.65),
            (1600, 0.55),
            (1600, 0.50),
            (1200, 0.60),
            (1200, 0.50),
            // swiftlint:disable:next trailing_comma
            (1200, 0.40),
        ]
        #expect(recordedSteps.count == expectedSteps.count)
        for (actual, expected) in zip(recordedSteps, expectedSteps) {
            #expect(actual.0 == expected.0)
            #expect(abs(actual.1 - expected.1) < 0.0001)
        }

        var stepIndex = 0
        let succeededAtLastStep = FeedbackDuckScreenshotEncoder.burnAndEncodeSync(
            cgImage: source,
            marks: []
        ) { _, _ in
            stepIndex += 1
            return stepIndex == 7 ? minimalJPEG : oversizedJPEG
        }
        #expect(succeededAtLastStep != nil)
        #expect(succeededAtLastStep?.cgImage.width == 1200)
        #expect(succeededAtLastStep?.cgImage.height == 600)
    }

    @Test("Hide mark snaps outward +2 px without anti-aliasing at both 1600 and 1200 ladder sizes")
    func hideMarkBurnsBlackEdgesAtBothLadderSizes() async throws {
        let solidWhite = try #require(
            ScreenshotEncoderTests.makeSolidCGImage(width: 2400, height: 1800, red: 255, green: 255, blue: 255)
        )
        let hideRect = CGRect(x: 200.4, y: 300.6, width: 240.3, height: 160.2)
        let marks: [ScreenshotMark] = [
            .hide(rect: hideRect),
            .box(rect: CGRect(x: 20, y: 20, width: 80, height: 40)),
            // swiftlint:disable:next trailing_comma
            .pen(points: [CGPoint(x: 30, y: 900), CGPoint(x: 400, y: 900)]),
        ]

        let burned1600 = try #require(
            await FeedbackDuckScreenshotEncoder.burnAndEncode(cgImage: solidWhite, marks: marks)
        )
        let decoded1600 = try #require(UIImage(data: burned1600.jpegData)?.cgImage)
        #expect(max(decoded1600.width, decoded1600.height) == 1600)
        Self.assertHideEdgesPureBlack(
            in: decoded1600,
            originalRect: hideRect,
            sourceLongSide: 2400,
            targetLongSide: 1600
        )

        let oversized = Data([0xFF, 0xD8])
            + Self.segment(marker: 0xDB, payload: [UInt8](repeating: 0x01, count: 460_810))
            + [0xFF, 0xD9]
        let burned1200 = try #require(
            FeedbackDuckScreenshotEncoder.burnAndEncodeSync(cgImage: solidWhite, marks: marks) { image, quality in
                max(image.size.width, image.size.height) > 1200
                    ? oversized
                    : image.jpegData(compressionQuality: quality)
            }
        )
        let decoded1200 = try #require(UIImage(data: burned1200.jpegData)?.cgImage)
        #expect(max(decoded1200.width, decoded1200.height) == 1200)
        Self.assertHideEdgesPureBlack(
            in: decoded1200,
            originalRect: hideRect,
            sourceLongSide: 2400,
            targetLongSide: 1200
        )
    }

    static func segment(marker: UInt8, payload: [UInt8]) -> [UInt8] {
        let length = payload.count + 2
        return [0xFF, marker, UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)] + payload
    }

    static func containsMetadataSegmentOrTrailingBytes(_ bytes: [UInt8]) -> Bool {
        var index = 2
        while index < bytes.count {
            guard bytes[index] == 0xFF else { return true }
            while index + 1 < bytes.count, bytes[index + 1] == 0xFF {
                index += 1
            }
            guard index + 1 < bytes.count else { return true }
            let marker = bytes[index + 1]
            if marker == 0xD9 {
                return index + 2 != bytes.count
            }
            if marker == 0x01 {
                index += 2
                continue
            }
            guard let nextIndex = advancePastSegment(bytes, marker: marker, at: index) else {
                return true
            }
            index = nextIndex
        }
        return true
    }

    private static func advancePastSegment(_ bytes: [UInt8], marker: UInt8, at index: Int) -> Int? {
        guard index + 3 < bytes.count else { return nil }
        let segmentLength = (Int(bytes[index + 2]) << 8) | Int(bytes[index + 3])
        guard segmentLength >= 2, index + 2 + segmentLength <= bytes.count else { return nil }
        if (0xE1 ... 0xEF).contains(marker) || marker == 0xFE {
            return nil
        }
        let bodyEnd = index + 2 + segmentLength
        return marker == 0xDA ? skipScanData(bytes, from: bodyEnd) : bodyEnd
    }

    private static func skipScanData(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            guard bytes[index] == 0xFF else {
                index += 1
                continue
            }
            guard index + 1 < bytes.count else { return nil }
            let next = bytes[index + 1]
            if next == 0x00 || (0xD0 ... 0xD7).contains(next) {
                index += 2
                continue
            }
            return index
        }
        return nil
    }

    private static func assertHideEdgesPureBlack(
        in cgImage: CGImage,
        originalRect: CGRect,
        sourceLongSide: CGFloat,
        targetLongSide: CGFloat
    ) {
        let scale = targetLongSide / sourceLongSide
        let snapped = FeedbackDuckScreenshotEncoder.snappedHideRect(
            originalRect,
            scale: scale,
            targetSize: CGSize(width: cgImage.width, height: cgImage.height)
        )
        let minX = Int(snapped.minX)
        let maxX = Int(snapped.maxX) - 1
        let minY = Int(snapped.minY)
        let maxY = Int(snapped.maxY) - 1
        let midX = (minX + maxX) / 2
        let midY = (minY + maxY) / 2

        let edgePoints = [
            (minX, minY), (maxX, minY), (minX, maxY), (maxX, maxY),
            // swiftlint:disable:next trailing_comma
            (midX, minY), (midX, maxY), (minX, midY), (maxX, midY), (midX, midY),
        ]
        for (pixelX, pixelY) in edgePoints {
            let sample = ScreenshotEncoderTests.pixelRGB(in: cgImage, pixelX: pixelX, pixelY: pixelY)
            #expect(sample != nil, "Missing pixel at (\(pixelX), \(pixelY))")
            if let sample {
                let msg = "Expected black at (\(pixelX), \(pixelY)), got \(sample)"
                #expect(sample.red <= 8 && sample.green <= 8 && sample.blue <= 8, "\(msg)")
            }
        }
    }
}
