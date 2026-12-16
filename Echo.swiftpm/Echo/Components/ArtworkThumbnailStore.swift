import SwiftUI
import UIKit
import ImageIO

/// Decode once off the main actor and share prepared pixels between cards and entrance animations.
actor ArtworkThumbnailStore {
    static let shared = ArtworkThumbnailStore()
    private let cache = NSCache<NSData, UIImage>()
    private var pending: [Data: Task<UIImage?, Never>] = [:]

    init() {
        // Only pages that hand over raw artwork bytes use this (collection heroes,
        // Bridge); song covers have their own cache below.
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 64
        // NSCache is thread-safe, so a memory warning empties it without the actor.
        ArtworkMemoryPressure.register { [cache] in cache.removeAllObjects() }
    }

    func thumbnail(_ data: Data?) async -> UIImage? {
        guard let data else { return nil }
        let key = data as NSData
        if let image = cache.object(forKey: key) { return image }
        if let task = pending[data] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            autoreleasepool {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 600,
                        kCGImageSourceShouldCacheImmediately: true
                      ] as CFDictionary) else { return nil }
                return UIImage(cgImage: pixels)
            }
        }
        pending[data] = task
        let image = await task.value
        pending.removeValue(forKey: data)
        if let image, let pixels = image.cgImage {
            cache.setObject(image, forKey: key, cost: pixels.bytesPerRow * pixels.height)
        }
        return image
    }
}

struct CachedSongArtwork: View {
    let data: Data?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else {
                Rectangle().fill(.thinMaterial)
                    .overlay { Image(systemName: "music.note").font(.title2) }
            }
        }
        .task(id: data) {
            image = nil
            let prepared = await ArtworkThumbnailStore.shared.thumbnail(data)
            guard !Task.isCancelled else { return }
            image = prepared
        }
    }
}

// MARK: - Song artwork by key

/// Identifies one song's artwork at one size without touching the artwork itself.
/// Views key their loading on this instead of on the image bytes, so a redraw never
/// reads a file or compares whole images.
struct SongArtworkKey: Hashable, Sendable {
    let id: UUID
    let revision: Int
    let pixels: Int

    init(_ song: Song, pixels: Int) {
        id = song.id
        revision = song.artworkRevision
        self.pixels = pixels
    }

    var cacheKey: NSString { "\(id.uuidString)|\(revision)|\(pixels)" as NSString }
}

/// Loads songs' covers by key, off the main thread.
enum SongArtworkLoader {
    /// Decoded, display-sized covers. Read synchronously while drawing, so scrolling
    /// back to a row shows its cover in the very first frame.
    static let decoded: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        // About 400 list covers (160 px, 100 KB each) or some 45 Home cards (500 px).
        // Covers that fall out are read again from the small JPEGs in Caches, which is
        // quick; the full-size originals are not decoded again.
        cache.totalCostLimit = 48 * 1024 * 1024
        ArtworkMemoryPressure.register { cache.removeAllObjects() }
        // The raw artwork bytes kept by the store are not needed under pressure either.
        ArtworkMemoryPressure.register { SongArtworkStore.shared.removeCachedData() }
        return cache
    }()

    static func cachedImage(_ key: SongArtworkKey) -> UIImage? {
        let image = decoded.object(forKey: key.cacheKey)
        EchoPerformance.countArtworkLookup(hit: image != nil)
        return image
    }

    /// The song's artwork bytes, read off the main thread.
    static func data(for song: Song?) async -> Data? {
        guard let song else { return nil }
        return await Task.detached(priority: .userInitiated) { song.coverData ?? song.imageData }.value
    }

    /// The song's cover as it is already decoded at any size, for a tap that needs it
    /// at once (the player's entrance animation). Never reads or decodes anything.
    static func anyCachedImage(for song: Song) -> UIImage? {
        for pixels in [500, 800, 320, 1200, 160] {
            if let image = decoded.object(forKey: SongArtworkKey(song, pixels: pixels).cacheKey) { return image }
        }
        return nil
    }

    /// A load in progress and how many views still wait for it, so the same cover in
    /// several places is read once, and a cover nobody waits for is not decoded.
    private struct Load {
        let task: Task<UIImage?, Never>
        var waiting: Int
    }

    /// Loads in progress, so the same cover in several places is read once.
    @MainActor private static var loading: [NSString: Load] = [:]

    /// The song's cover at `key.pixels`, read and decoded off the main thread.
    @MainActor static func image(for song: Song, key: SongArtworkKey) async -> UIImage? {
        if let hit = cachedImage(key) { return hit }
        let cacheKey = key.cacheKey
        let task: Task<UIImage?, Never>
        if let running = loading[cacheKey] {
            task = running.task
            loading[cacheKey]?.waiting += 1
        } else {
            task = Task.detached(priority: .userInitiated) { () -> UIImage? in
                let cacheKey = key.cacheKey
                guard SongArtworkStore.shared.hasArtwork(for: song.id) else { return nil }
                // A few covers at a time: dozens decoding at once while scrolling Home
                // took every core and the main thread with them.
                await ArtworkDecodeGate.shared.enter()
                // Scrolled past while waiting for its turn: leave the slot to covers on screen.
                guard !Task.isCancelled else {
                    await ArtworkDecodeGate.shared.leave()
                    EchoPerformance.countArtworkSkipped()
                    return nil
                }
                let state = EchoPerformance.beginArtworkDecode()
                let image = Self.read(song, key: key)
                EchoPerformance.endArtworkDecode(state)
                await ArtworkDecodeGate.shared.leave()
                // Kept even when its view has gone, so scrolling back shows it at once.
                if let image, let cg = image.cgImage {
                    decoded.setObject(image, forKey: cacheKey, cost: cg.bytesPerRow * cg.height)
                }
                return image
            }
            loading[cacheKey] = Load(task: task, waiting: 1)
        }
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor in stopWaiting(for: key, task: task) }
        }
        if !Task.isCancelled { stopWaiting(for: key, task: task) }
        return image
    }

    /// One view no longer waits for a cover. When none do, a load that has not started
    /// decoding is cancelled and forgotten, so a later request starts a fresh one.
    @MainActor private static func stopWaiting(for key: SongArtworkKey, task: Task<UIImage?, Never>) {
        let cacheKey = key.cacheKey
        guard var load = loading[cacheKey], load.task == task else { return }
        load.waiting -= 1
        if load.waiting > 0 {
            loading[cacheKey] = load
        } else {
            loading[cacheKey] = nil
            task.cancel()
        }
    }

    private static func read(_ song: Song, key: SongArtworkKey) -> UIImage? {
        if let small = SongThumbnailDiskCache.image(for: key) { return small }
        guard let data = song.coverData ?? song.imageData else { return nil }
        let decoded: UIImage? = autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: key.pixels,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: pixels)
        }
        if let decoded { SongThumbnailDiskCache.store(decoded, for: key) }
        return decoded
    }
}

/// Lets a few covers decode at once. The newest request goes first: while scrolling,
/// the covers coming into view matter more than the ones already scrolled past.
actor ArtworkDecodeGate {
    static let shared = ArtworkDecodeGate(limit: 3)
    private let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func enter() async {
        if running < limit { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeLast().resume() }
    }
}

/// A song's cover, loaded by key off the main thread at the size it is shown.
struct SongCoverImage: View {
    let song: Song
    /// Pixel size of the decoded image: about the point size × 3.
    var pixels: Int = 300
    var symbolFont: Font = .title2
    @State private var image: UIImage?
    @State private var loadedKey: SongArtworkKey?

    var body: some View {
        let key = SongArtworkKey(song, pixels: pixels)
        let shown = loadedKey == key ? image : SongArtworkLoader.cachedImage(key)
        ZStack {
            if let shown {
                Image(uiImage: shown).resizable().scaledToFill()
            } else {
                // A plain fill: a material blurs what is behind every empty cover.
                Rectangle().fill(Color(.secondarySystemFill))
                    .overlay { Image(systemName: "music.note").font(symbolFont).foregroundStyle(.secondary) }
            }
        }
        .task(id: key) {
            let loaded = await SongArtworkLoader.image(for: song, key: key)
            guard !Task.isCancelled else { return }
            image = loaded
            loadedKey = key
        }
    }
}


/// Small covers (lists, rails) saved once as JPEG in Caches, so the first frame of a
/// cover does not read and shrink the full-size artwork again after every launch.
/// The key holds the artwork revision, so a new cover gets a new file. iOS may clear
/// Caches at any time; the cover is then made again from the original.
enum SongThumbnailDiskCache {
    /// Covers up to Home's large cards; bigger ones (the player) are read from the original.
    static let maxPixels = 800
    private static let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoArtworkThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func url(for key: SongArtworkKey) -> URL {
        folder.appendingPathComponent("\(key.id.uuidString)-\(key.revision)-\(key.pixels).jpg")
    }

    static func image(for key: SongArtworkKey) -> UIImage? {
        guard key.pixels <= maxPixels,
              let data = try? Data(contentsOf: url(for: key)),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cg)
    }

    static func store(_ image: UIImage, for key: SongArtworkKey) {
        guard key.pixels <= maxPixels, let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: url(for: key), options: .atomic)
    }
}

/// Empties Echo's artwork caches when iOS reports memory pressure. NSCache also gives
/// memory back on its own, but not before the system has to ask apps to quit. Each
/// cache registers how it is emptied; images already on screen stay where they are.
enum ArtworkMemoryPressure {
    private static let lock = NSLock()
    /// Guarded by `lock`; handlers run on the main thread.
    nonisolated(unsafe) private static var handlers: [() -> Void] = []
    private static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { _ in purge() }

    /// Adds a cache to empty under memory pressure.
    static func register(_ handler: @escaping () -> Void) {
        _ = observer
        lock.lock()
        handlers.append(handler)
        lock.unlock()
    }

    static func purge() {
        lock.lock()
        let current = handlers
        lock.unlock()
        current.forEach { $0() }
        EchoPerformance.logArtworkStatistics(reason: "memory warning")
    }
}
