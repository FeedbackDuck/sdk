import CoreGraphics
import Foundation
import UIKit

enum ScreenshotTool: String, Sendable, CaseIterable {
    case pen
    case box
    case hide
}

enum ScreenshotMark: Sendable, Equatable {
    case pen(points: [CGPoint])
    case box(rect: CGRect)
    case hide(rect: CGRect)
}

struct BurnedScreenshot: Sendable {
    let jpegData: Data
    let cgImage: CGImage
}

enum FeedbackDuckScreenshotEncoder {
    static let maxLongSidePx: CGFloat = 1600
    static let fallbackLongSidePx: CGFloat = 1200
    static let minBoxHideSidePx: CGFloat = 8
    static let primaryQualityLadder: [CGFloat] = [0.75, 0.65, 0.55, 0.50]
    static let fallbackQualityLadder: [CGFloat] = [0.60, 0.50, 0.40]
    static let markColor = UIColor(
        red: 0xE5 / 255.0,
        green: 0x48 / 255.0,
        blue: 0x4D / 255.0,
        alpha: 1.0
    )

    static func strokeWidth(forImageSize size: CGSize) -> CGFloat {
        max(3.0, max(size.width, size.height) * 0.006)
    }

    static func normalizedRect(from start: CGPoint, to end: CGPoint) -> CGRect? {
        let originX = min(start.x, end.x)
        let originY = min(start.y, end.y)
        let width = abs(end.x - start.x)
        let height = abs(end.y - start.y)
        guard width >= minBoxHideSidePx, height >= minBoxHideSidePx else {
            return nil
        }
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    static func toImagePoint(_ viewPoint: CGPoint, viewSize: CGSize, imageSize: CGSize) -> CGPoint {
        guard viewSize.width > 0, viewSize.height > 0 else { return .zero }
        let clampedX = min(max(viewPoint.x / viewSize.width, 0), 1) * imageSize.width
        let clampedY = min(max(viewPoint.y / viewSize.height, 0), 1) * imageSize.height
        return CGPoint(x: clampedX, y: clampedY)
    }

    static func toViewPoint(_ imagePoint: CGPoint, imageSize: CGSize, viewSize: CGSize) -> CGPoint {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        return CGPoint(
            x: imagePoint.x * (viewSize.width / imageSize.width),
            y: imagePoint.y * (viewSize.height / imageSize.height)
        )
    }

    static func toViewRect(_ imageRect: CGRect, imageSize: CGSize, viewSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scaleX = viewSize.width / imageSize.width
        let scaleY = viewSize.height / imageSize.height
        return CGRect(
            x: imageRect.origin.x * scaleX,
            y: imageRect.origin.y * scaleY,
            width: imageRect.width * scaleX,
            height: imageRect.height * scaleY
        )
    }

    static func pixelSize(of image: UIImage) -> CGSize {
        if let cgImage = image.cgImage {
            return CGSize(width: cgImage.width, height: cgImage.height)
        }
        return CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    nonisolated static func burnAndEncode(cgImage: CGImage, marks: [ScreenshotMark]) async -> BurnedScreenshot? {
        await Task.detached(priority: .userInitiated) {
            burnAndEncodeSync(cgImage: cgImage, marks: marks)
        }.value
    }

    nonisolated static func burnAndEncodeSync(
        cgImage: CGImage,
        marks: [ScreenshotMark],
        jpegEncoder: (UIImage, CGFloat) -> Data? = { $0.jpegData(compressionQuality: $1) }
    ) -> BurnedScreenshot? {
        if let primary = encodeStep(
            cgImage: cgImage,
            marks: marks,
            maxLongSide: maxLongSidePx,
            qualities: primaryQualityLadder,
            jpegEncoder: jpegEncoder
        ) {
            return primary
        }
        return encodeStep(
            cgImage: cgImage,
            marks: marks,
            maxLongSide: fallbackLongSidePx,
            qualities: fallbackQualityLadder,
            jpegEncoder: jpegEncoder
        )
    }

    private nonisolated static func encodeStep(
        cgImage: CGImage,
        marks: [ScreenshotMark],
        maxLongSide: CGFloat,
        qualities: [CGFloat],
        jpegEncoder: (UIImage, CGFloat) -> Data?
    ) -> BurnedScreenshot? {
        guard let (image, outputCG) = renderBurnedImage(
            cgImage: cgImage,
            marks: marks,
            maxLongSide: maxLongSide
        ) else {
            return nil
        }

        for quality in qualities {
            guard
                let raw = jpegEncoder(image, quality),
                let clean = stripMetadata(fromJPEG: raw),
                clean.count <= FeedbackDuckContract.maximumScreenshotBytes
            else { continue }
            return BurnedScreenshot(jpegData: clean, cgImage: outputCG)
        }
        return nil
    }

    nonisolated static func renderBurnedImage(
        cgImage: CGImage,
        marks: [ScreenshotMark],
        maxLongSide: CGFloat
    ) -> (UIImage, CGImage)? {
        let srcWidth = CGFloat(cgImage.width)
        let srcHeight = CGFloat(cgImage.height)
        guard srcWidth > 0, srcHeight > 0 else { return nil }

        let scale = min(1.0, maxLongSide / max(srcWidth, srcHeight))
        let targetWidth = max(1, (srcWidth * scale).rounded())
        let targetHeight = max(1, (srcHeight * scale).rounded())
        let targetSize = CGSize(width: targetWidth, height: targetHeight)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        format.preferredRange = .standard

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { context in
            let baseImage = UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
            baseImage.draw(in: CGRect(origin: .zero, size: targetSize))

            let cgContext = context.cgContext
            let scaledStroke = strokeWidth(forImageSize: CGSize(width: srcWidth, height: srcHeight)) * scale
            draw(
                marks: marks,
                in: cgContext,
                scale: scale,
                strokeWidth: scaledStroke,
                targetSize: targetSize
            )
        }

        guard let outputCG = rendered.cgImage else { return nil }
        return (UIImage(cgImage: outputCG, scale: 1.0, orientation: .up), outputCG)
    }

    nonisolated static func snappedHideRect(
        _ rect: CGRect,
        scale: CGFloat,
        targetSize: CGSize
    ) -> CGRect {
        let left = floor(rect.minX * scale) - 2
        let top = floor(rect.minY * scale) - 2
        let right = ceil(rect.maxX * scale) + 2
        let bottom = ceil(rect.maxY * scale) + 2
        let raw = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        return raw.intersection(CGRect(origin: .zero, size: targetSize))
    }

    /// Fails closed on any JPEG anomaly, strips APP1-APP15 and COM everywhere (including between scans),
    /// and stops at EOI while dropping trailing bytes.
    nonisolated static func stripMetadata(fromJPEG data: Data) -> Data? {
        FeedbackDuckJPEGStripper.strip(fromJPEG: data)
    }

    private nonisolated static func draw(
        marks: [ScreenshotMark],
        in cgContext: CGContext,
        scale: CGFloat,
        strokeWidth: CGFloat,
        targetSize: CGSize
    ) {
        for mark in marks {
            switch mark {
            case let .pen(points):
                guard let first = points.first else { continue }
                cgContext.saveGState()
                cgContext.setStrokeColor(markColor.cgColor)
                cgContext.setLineWidth(strokeWidth)
                cgContext.setLineCap(.round)
                cgContext.setLineJoin(.round)
                cgContext.beginPath()
                let scaledFirst = CGPoint(x: first.x * scale, y: first.y * scale)
                cgContext.move(to: scaledFirst)
                if points.count == 1 {
                    cgContext.addLine(to: scaledFirst)
                } else {
                    for point in points.dropFirst() {
                        cgContext.addLine(to: CGPoint(x: point.x * scale, y: point.y * scale))
                    }
                }
                cgContext.strokePath()
                cgContext.restoreGState()

            case let .box(rect):
                let scaledRect = CGRect(
                    x: rect.origin.x * scale,
                    y: rect.origin.y * scale,
                    width: rect.width * scale,
                    height: rect.height * scale
                )
                cgContext.saveGState()
                cgContext.setStrokeColor(markColor.cgColor)
                cgContext.setLineWidth(strokeWidth)
                cgContext.setLineJoin(.round)
                cgContext.stroke(scaledRect)
                cgContext.restoreGState()

            case let .hide(rect):
                let hideRect = snappedHideRect(rect, scale: scale, targetSize: targetSize)
                guard !hideRect.isNull, !hideRect.isEmpty else { continue }
                cgContext.saveGState()
                cgContext.setShouldAntialias(false)
                cgContext.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                cgContext.fill(hideRect)
                cgContext.restoreGState()
            }
        }
    }
}

@MainActor
protocol FeedbackDuckScreenshotCapturing: AnyObject, Sendable {
    var frameWaitDuration: Duration { get }
    var captureBudgetDuration: Duration { get }
    func captureKeyWindowNow() -> CGImage?
    func captureKeyWindowAsync() async -> CGImage?
}

@MainActor
final class UIKitScreenshotCapturer: FeedbackDuckScreenshotCapturing {
    static let defaultFrameWaitDuration: Duration = .milliseconds(25)
    static let defaultCaptureBudgetDuration: Duration = .milliseconds(3000)

    let frameWaitDuration: Duration = defaultFrameWaitDuration
    let captureBudgetDuration: Duration = defaultCaptureBudgetDuration

    func captureKeyWindowNow() -> CGImage? {
        guard let window = foregroundActiveKeyWindow() else { return nil }
        return Self.capture(window: window)
    }

    func captureKeyWindowAsync() async -> CGImage? {
        captureKeyWindowNow()
    }

    func foregroundActiveKeyWindow() -> UIWindow? {
        let activeScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }

        for scene in activeScenes {
            let appWindows = scene.windows.filter { !($0 is FeedbackDuckOverlayWindow) }
            let candidate = scene.keyWindow.flatMap { $0 is FeedbackDuckOverlayWindow ? nil : $0 }
                ?? appWindows.first(where: \.isKeyWindow)
                ?? appWindows.first(where: { !$0.isHidden })
            if let window = candidate {
                return window
            }
        }
        return nil
    }

    static func capture(window: UIWindow) -> CGImage? {
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let longSidePoints = max(bounds.width, bounds.height)
        let maxScale = FeedbackDuckScreenshotEncoder.maxLongSidePx / longSidePoints
        let targetScale = min(window.screen.scale, maxScale)

        let format = UIGraphicsImageRendererFormat()
        format.scale = targetScale
        format.opaque = true
        format.preferredRange = .standard

        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let rendered = renderer.image { _ in
            _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        return rendered.cgImage
    }
}

@MainActor
final class CaptureContinuationGate {
    private var continuation: CheckedContinuation<CGImage?, Never>?
    private var captureTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    func start(
        capturer: any FeedbackDuckScreenshotCapturing,
        continuation: CheckedContinuation<CGImage?, Never>,
        clock: ContinuousClock,
        start: ContinuousClock.Instant
    ) {
        self.continuation = continuation
        let frameWait = capturer.frameWaitDuration
        let budget = capturer.captureBudgetDuration
        captureTask = Task { @MainActor in
            try? await Task.sleep(for: frameWait)
            guard !Task.isCancelled else {
                self.finish(with: nil)
                return
            }
            let image = await capturer.captureKeyWindowAsync()
            let elapsed = start.duration(to: clock.now)
            self.finish(with: elapsed > budget ? nil : image)
        }
        timeoutTask = Task { @MainActor in
            try? await Task.sleep(for: budget)
            self.finish(with: nil)
        }
    }

    func cancel() {
        finish(with: nil)
    }

    private func finish(with image: CGImage?) {
        guard let continuation else { return }
        self.continuation = nil
        captureTask?.cancel()
        timeoutTask?.cancel()
        captureTask = nil
        timeoutTask = nil
        continuation.resume(returning: image)
    }
}
