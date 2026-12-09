import AVFoundation
import UIKit

/// First-frame thumbnail for the video row and the Preview panel.
enum FeedbackDuckVideoThumbnail {
    /// Generates at time 0. Returns nil when the file is gone or unreadable.
    static func image(for url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 288, height: 208)
        do {
            let (cgImage, _) = try await generator.image(at: .zero)
            return UIImage(cgImage: cgImage)
        } catch {
            return nil
        }
    }
}
