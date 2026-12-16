import UIKit
import ImageIO

/// Decoded artwork survives lazy row recycling and is shared between tabs.
@MainActor
final class PodcastArtworkCache {
    static let shared = PodcastArtworkCache()
    private let images = NSCache<NSURL, UIImage>()
    private var requests: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        images.totalCostLimit = 32 * 1_024 * 1_024
        ArtworkMemoryPressure.register { [images] in images.removeAllObjects() }
    }

    /// Podcast covers are often 1400–3000 px. `UIImage(data:)` decoded them at full size
    /// (up to 36 MB each) on the main thread when first drawn; the largest place they
    /// appear is 210 points, so 640 px is enough and decoding happens in the background.
    nonisolated static let maxPixels = 640

    nonisolated static func decode(_ data: Data) -> UIImage? {
        autoreleasepool {
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                   kCGImageSourceShouldCacheImmediately: true
               ] as CFDictionary) {
                return UIImage(cgImage: image)
            }
            return UIImage(data: data)
        }
    }

    func cachedImage(for url: URL?) -> UIImage? {
        guard let url else { return nil }
        return images.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        if let request = requests[url] { return await request.value }

        // A disappearing row must not cancel a request another row is using.
        let request = Task<UIImage?, Never> {
            if let data = PodcastStore.shared.artwork(for: url),
               let image = await Task.detached(priority: .userInitiated, operation: { Self.decode(data) }).value {
                return image
            }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let response = response as? HTTPURLResponse,
                      (200...299).contains(response.statusCode) else { return nil }
                return await Task.detached(priority: .userInitiated) { Self.decode(data) }.value
            } catch {
                return nil
            }
        }
        requests[url] = request
        let image = await request.value
        if let image {
            let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            images.setObject(image, forKey: url as NSURL, cost: cost)
        }
        requests[url] = nil
        return image
    }
}
