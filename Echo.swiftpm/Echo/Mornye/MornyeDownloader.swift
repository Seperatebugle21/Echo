import Foundation
import Observation
#if ECHO_WITH_MORNYE
import Flutter
#endif

// ============================================================
// MARK: - Mornye downloader
// ============================================================
//
// Fetch → Mornye: Echo's own screens for Mornye's sources and search. They
// talk to Mornye's Dart side (lib/services/echo_downloader_bridge.dart) over
// the `mornye/echo_downloader` channel, so sources and settings are the
// same ones Mornye's screens show. A song downloads through Mornye's queue
// and then goes through Fetch like any other download.

/// Calls into Mornye's downloader bridge.
@MainActor
@Observable
final class MornyeDownloader {

    static let shared = MornyeDownloader()

    enum Failure: LocalizedError {
        case unavailable
        case notReady
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unavailable: return EchoLocalization.string("mornye_unavailable_message")
            case .notReady: return EchoLocalization.string("mornye_downloader_not_ready")
            case .failed(let message):
                return message.isEmpty ? EchoLocalization.string("mornye_downloader_failed") : message
            }
        }
    }

    /// The last overview, so a screen opens on what it showed before.
    private(set) var overview: MornyeOverview?

    @ObservationIgnored private var ready = false
    @ObservationIgnored private var readying: Task<Bool, Never>?
    @ObservationIgnored private var downloads: [String: PendingDownload] = [:]
    /// Events of a download that arrived before its id was known.
    @ObservationIgnored private var early: [String: [[String: Any]]] = [:]

    private struct PendingDownload {
        let continuation: CheckedContinuation<MornyeDownloadedFile, Error>
        let progress: (MornyeDownloadProgress) -> Void
    }

    private init() {}

    // ========================================================
    // MARK: - Calls
    // ========================================================

    func call(_ method: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        #if ECHO_WITH_MORNYE
        guard await waitUntilReady() else { throw Failure.notReady }
        let result = await invoke(method, arguments)
        if let error = result as? FlutterError {
            throw Failure.failed(error.message ?? error.code)
        }
        if let object = result as? NSObject, object === FlutterMethodNotImplemented {
            throw Failure.notReady
        }
        return result
        #else
        throw Failure.unavailable
        #endif
    }

    #if ECHO_WITH_MORNYE
    private func invoke(_ method: String, _ arguments: [String: Any]) async -> Any? {
        let channel = MornyeEngine.shared.downloaderChannel()
        return await withCheckedContinuation { continuation in
            channel.invokeMethod(method, arguments: arguments) { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// Mornye's Dart side answers once it has started; until then a call
    /// waits (at most half a minute).
    private func waitUntilReady() async -> Bool {
        if ready { return true }
        if let readying { return await readying.value }
        let task = Task { @MainActor () -> Bool in
            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                if ready { return true }
                if await invoke("ping", [:]) as? Bool == true {
                    ready = true
                    return true
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            return ready
        }
        readying = task
        let result = await task.value
        readying = nil
        return result
    }
    #endif

    /// An event from Mornye's side of the channel.
    func receive(_ event: [String: Any]) {
        let type = event["type"] as? String ?? ""
        if type == "ready" { ready = true; return }
        #if ECHO_WITH_MORNYE
        if type == "verificationEnded" {
            MornyeVerification.shared.ended(
                extensionId: event["extensionId"] as? String ?? "",
                verified: event["success"] as? Bool ?? false
            )
            return
        }
        #endif
        guard let id = event["id"] as? String else { return }
        guard let pending = downloads[id] else {
            early[id, default: []].append(event)
            return
        }
        switch type {
        case "progress":
            pending.progress(MornyeDownloadProgress(event))
        case "done":
            downloads[id] = nil
            if let path = event["path"] as? String {
                let lyrics = EmbeddedLyrics.usable(event["lyrics"] as? String)
                pending.continuation.resume(returning: MornyeDownloadedFile(
                    url: URL(fileURLWithPath: path),
                    lyrics: lyrics,
                    motionArtwork: (event["motionArtwork"] as? String).map { URL(fileURLWithPath: $0) },
                    motionRatio: (event["motionRatio"] as? NSNumber)?.doubleValue
                ))
            } else {
                pending.continuation.resume(throwing: Failure.failed(""))
            }
        case "failed":
            downloads[id] = nil
            pending.continuation.resume(throwing: Failure.failed(event["error"] as? String ?? ""))
        default:
            break
        }
    }

    // ========================================================
    // MARK: - Sources
    // ========================================================

    @discardableResult
    func loadOverview(refresh: Bool = false) async throws -> MornyeOverview {
        let result = try await call(refresh ? "refresh" : "overview")
        var overview = MornyeOverview(result as? [String: Any] ?? [:])
        // Downloads use the default source and quality unless you turn asking on:
        // asking before every download is now off, also for an existing install (once).
        if overview.isReady, !UserDefaults.standard.bool(forKey: Self.askOffMigrationKey) {
            UserDefaults.standard.set(true, forKey: Self.askOffMigrationKey)
            if overview.asksQuality {
                _ = try? await call("setAskQuality", ["enabled": false])
                if let reloaded = try? await call("overview") as? [String: Any] { overview = MornyeOverview(reloaded) }
            }
        }
        self.overview = overview
        Self.remember(overview)
        return overview
    }

    private static let askOffMigrationKey = "mornye.askOffByDefault"

    // MARK: Remembered sources
    //
    // Fetch lists Mornye's sources by name before Mornye has started, so
    // the names are kept from the last time it reported them.

    private static let searchProvidersKey = "mornye.knownSearchProviders"
    private static let downloadServicesKey = "mornye.knownDownloadServices"

    /// Mornye's search sources as id and name, from memory when it has not started.
    var knownSearchProviders: [(id: String, name: String)] {
        if let overview, overview.isReady { return overview.searchProviders.map { ($0.id, $0.name) } }
        return Self.remembered(Self.searchProvidersKey)
    }

    /// Mornye's download sources as id and name, from memory when it has not started.
    var knownDownloadServices: [(id: String, name: String)] {
        if let overview, overview.isReady { return overview.downloadServices.map { ($0.id, $0.name) } }
        return Self.remembered(Self.downloadServicesKey)
    }

    private static func remember(_ overview: MornyeOverview) {
        guard overview.isReady else { return }
        let defaults = UserDefaults.standard
        defaults.set(overview.searchProviders.map { ["id": $0.id, "name": $0.name] }, forKey: searchProvidersKey)
        defaults.set(overview.downloadServices.map { ["id": $0.id, "name": $0.name] }, forKey: downloadServicesKey)
    }

    private static func remembered(_ key: String) -> [(id: String, name: String)] {
        (UserDefaults.standard.array(forKey: key) as? [[String: String]] ?? []).compactMap { entry in
            guard let id = entry["id"], !id.isEmpty else { return nil }
            return (id, entry["name"] ?? id)
        }
    }

    /// Adds a repository; returns why it was not added, or nil.
    func addRepository(_ url: String) async throws -> String? {
        let result = try await call("addRepository", ["url": url]) as? [String: Any] ?? [:]
        let status = result["status"] as? String ?? ""
        try? await loadOverview()
        switch status {
        case "added": return nil
        case "duplicate": return EchoLocalization.string("mornye_repository_duplicate")
        default:
            let error = result["error"] as? String ?? ""
            return error.isEmpty ? EchoLocalization.string("mornye_downloader_failed") : error
        }
    }

    func removeRepository(_ url: String) async throws {
        _ = try await call("removeRepository", ["url": url])
        try? await loadOverview()
    }

    func install(_ entry: MornyeCatalogEntry) async throws -> Bool {
        let ok = try await call("install", ["id": entry.id, "registryUrl": entry.registryURL]) as? Bool ?? false
        try? await loadOverview()
        return ok
    }

    func update(_ id: String) async throws -> Bool {
        let ok = try await call("update", ["id": id]) as? Bool ?? false
        try? await loadOverview()
        return ok
    }

    func remove(_ id: String) async throws {
        _ = try await call("remove", ["id": id])
        try? await loadOverview()
    }

    func setEnabled(_ id: String, _ enabled: Bool) async throws {
        _ = try await call("setEnabled", ["id": id, "enabled": enabled])
        try? await loadOverview()
    }

    func setSearchProvider(_ id: String?) async throws {
        var arguments: [String: Any] = [:]
        if let id { arguments["id"] = id }
        _ = try await call("setSearchProvider", arguments)
        try? await loadOverview()
    }

    func setAskQuality(_ enabled: Bool) async throws {
        _ = try await call("setAskQuality", ["enabled": enabled])
        try? await loadOverview()
    }

    func setDownloadService(_ id: String) async throws {
        _ = try await call("setDownloadService", ["id": id])
        try? await loadOverview()
    }

    func setDefaultQuality(_ id: String) async throws {
        _ = try await call("setDefaultQuality", ["quality": id])
        try? await loadOverview()
    }

    func settings(of id: String) async throws -> [MornyeSettingField] {
        let result = try await call("extensionSettings", ["id": id]) as? [String: Any] ?? [:]
        return (result["fields"] as? [[String: Any]] ?? []).map(MornyeSettingField.init)
    }

    func saveSettings(of id: String, values: [String: Any]) async throws -> Bool {
        try await call("saveExtensionSettings", ["id": id, "values": values]) as? Bool ?? false
    }

    /// Runs a setting's action (signing in, for example); returns its message.
    func runAction(_ action: String, of id: String) async throws -> String? {
        let result = try await call("runExtensionAction", ["id": id, "action": action]) as? [String: Any] ?? [:]
        if result["success"] as? Bool == false {
            throw Failure.failed(result["error"] as? String ?? "")
        }
        return result["message"] as? String
    }

    // ========================================================
    // MARK: - Search
    // ========================================================

    func search(_ query: String, provider: String?, filter: String?) async throws -> [MornyeItem] {
        var arguments: [String: Any] = ["query": query]
        if let provider { arguments["provider"] = provider }
        if let filter { arguments["filter"] = filter }
        let result = try await call("search", arguments)
        return (result as? [[String: Any]] ?? []).map(MornyeItem.init)
    }

    /// Songs like `seeds` (Echo's songs to start from, most important first)
    /// from the source Mornye uses for its own recommendations.
    func suggest(seeds: [Song], round: Int, limit: Int) async throws -> [MornyeItem] {
        let payload: [[String: Any]] = seeds.map {
            ["title": $0.title, "artist": $0.artist, "album": $0.album ?? ""]
        }
        let result = try await call("suggest", ["seeds": payload, "round": round, "limit": limit])
        return (result as? [[String: Any]] ?? []).map(MornyeItem.init)
    }

    func collection(_ item: MornyeItem) async throws -> MornyeCollection {
        var arguments: [String: Any] = ["kind": item.kind.rawValue, "id": item.id, "provider": item.provider]
        arguments["name"] = item.title
        if let cover = item.coverURL { arguments["coverUrl"] = cover.absoluteString }
        let result = try await call("collection", arguments)
        return MornyeCollection(result as? [String: Any] ?? [:])
    }

    /// What a pasted link opens: songs, an album or playlist, or an artist.
    /// Mornye's home feed (spotlight, top albums, playlists, artists), from
    /// `provider` when it has one, else the one Mornye uses.
    func homeFeed(provider: String?) async throws -> MornyeHomeFeed {
        MornyeHomeFeed(try await homeFeedMap(provider: provider))
    }

    /// The home feed as it came from Mornye, to keep on disk.
    func homeFeedMap(provider: String?) async throws -> [String: Any] {
        var arguments: [String: Any] = [:]
        if let provider { arguments["provider"] = provider }
        return try await call("homeFeed", arguments) as? [String: Any] ?? [:]
    }

    /// A link that plays the song's preview, or nil when there is none.
    func previewURL(track: String) async throws -> URL? {
        let result = try await call("preview", ["track": track])
        return (result as? String).flatMap(URL.init(string:))
    }

    func open(link: String) async throws -> MornyeLinkResult {
        let result = try await call("link", ["url": link]) as? [String: Any] ?? [:]
        return MornyeLinkResult(result)
    }

    // ========================================================
    // MARK: - Downloads
    // ========================================================

    /// Downloads a song through Mornye into `folder`; returns the file and
    /// the lyrics Mornye found for it.
    /// Cancelling the task cancels the download in Mornye's queue.
    func download(
        track: String,
        service: String? = nil,
        quality: String? = nil,
        into folder: URL,
        started: @escaping (String) -> Void,
        progress: @escaping (MornyeDownloadProgress) -> Void
    ) async throws -> MornyeDownloadedFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var arguments: [String: Any] = ["track": track, "destination": folder.path]
        if let service { arguments["service"] = service }
        if let quality { arguments["quality"] = quality }
        let result = try await call("download", arguments) as? [String: Any]
        guard let id = result?["id"] as? String else { throw Failure.failed("") }
        started(id)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                downloads[id] = PendingDownload(continuation: continuation, progress: progress)
                for event in early.removeValue(forKey: id) ?? [] { receive(event) }
            }
        } onCancel: {
            Task { @MainActor in MornyeDownloader.shared.cancel(id) }
        }
    }

    /// Stops a download in Mornye's queue.
    func cancel(_ id: String) {
        if let pending = downloads.removeValue(forKey: id) {
            pending.continuation.resume(throwing: CancellationError())
        }
        early[id] = nil
        Task { _ = try? await call("cancel", ["id": id]) }
    }
}


// ============================================================
// MARK: - Models
// ============================================================

struct MornyeDownloadProgress {
    /// queued, downloading or finalizing.
    let stage: String
    let fraction: Double
    let megabytesPerSecond: Double

    init(_ event: [String: Any]) {
        stage = event["stage"] as? String ?? ""
        fraction = min(max((event["progress"] as? NSNumber)?.doubleValue ?? 0, 0), 1)
        megabytesPerSecond = (event["speed"] as? NSNumber)?.doubleValue ?? 0
    }
}

struct MornyeOverview {
    let isReady: Bool
    let error: String?
    let searchProvider: String?
    let searchProviders: [MornyeSearchProvider]
    let downloadService: String
    let downloadServices: [MornyeService]
    /// Whether Mornye asks for a source and quality before each download.
    let asksQuality: Bool
    let defaultQuality: String
    let repositories: [MornyeRepository]
    let extensions: [MornyeExtension]
    let catalog: [MornyeCatalogEntry]

    init(_ map: [String: Any]) {
        isReady = map["ready"] as? Bool ?? false
        error = (map["error"] as? String) ?? (map["repositoryError"] as? String)
        searchProvider = map["searchProvider"] as? String
        searchProviders = (map["searchProviders"] as? [[String: Any]] ?? []).map(MornyeSearchProvider.init)
        downloadService = map["downloadService"] as? String ?? ""
        downloadServices = (map["downloadServices"] as? [[String: Any]] ?? []).map(MornyeService.init)
        asksQuality = map["askQuality"] as? Bool ?? true
        defaultQuality = map["defaultQuality"] as? String ?? ""
        repositories = (map["repositories"] as? [[String: Any]] ?? []).map(MornyeRepository.init)
        extensions = (map["extensions"] as? [[String: Any]] ?? []).map(MornyeExtension.init)
        catalog = (map["catalog"] as? [[String: Any]] ?? []).map(MornyeCatalogEntry.init)
    }

    var updatesAvailable: Int { extensions.filter(\.hasUpdate).count }
    var enabledCount: Int { extensions.filter(\.isEnabled).count }
    var canSearch: Bool { !searchProviders.isEmpty }
    var canDownload: Bool { !downloadService.isEmpty }

    func name(of id: String?) -> String? {
        guard let id else { return nil }
        return extensions.first { $0.id == id }?.name
    }
}

struct MornyeSearchProvider: Identifiable, Hashable {
    let id: String
    let name: String
    let iconPath: String?
    let placeholder: String?
    let filters: [MornyeFilter]

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        name = map["name"] as? String ?? ""
        iconPath = map["iconPath"] as? String
        placeholder = map["placeholder"] as? String
        filters = (map["filters"] as? [[String: Any]] ?? []).map(MornyeFilter.init)
    }
}

struct MornyeFilter: Identifiable, Hashable {
    let id: String
    let label: String

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        label = map["label"] as? String ?? id
    }
}

struct MornyeService: Identifiable, Hashable {
    let id: String
    let name: String
    let iconPath: String?
    let qualities: [MornyeQuality]

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        name = map["name"] as? String ?? ""
        iconPath = map["iconPath"] as? String
        qualities = (map["qualities"] as? [[String: Any]] ?? []).map(MornyeQuality.init)
    }
}

/// A quality a download source offers, such as FLAC or MP3 320.
struct MornyeQuality: Identifiable, Hashable {
    let id: String
    let label: String
    let summary: String?

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        label = map["label"] as? String ?? id
        summary = (map["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Echo's own names for the qualities Mornye names itself.
    var title: String {
        switch id.uppercased() {
        case "LOSSLESS": return EchoLocalization.string("mornye_quality_lossless")
        case "HI_RES": return EchoLocalization.string("mornye_quality_hires")
        case "HI_RES_LOSSLESS": return EchoLocalization.string("mornye_quality_hires_max")
        default: return label
        }
    }

    var detail: String? {
        switch id.uppercased() {
        case "LOSSLESS": return EchoLocalization.string("mornye_quality_lossless_detail")
        case "HI_RES": return EchoLocalization.string("mornye_quality_hires_detail")
        case "HI_RES_LOSSLESS": return EchoLocalization.string("mornye_quality_hires_max_detail")
        default: return summary
        }
    }

    var systemImage: String {
        let upper = id.uppercased()
        if upper.hasPrefix("HI_RES") { return "sparkles" }
        if upper == "LOSSLESS" || upper.contains("FLAC") { return "waveform" }
        if upper.hasPrefix("MP3") || upper.hasPrefix("AAC") || upper.hasPrefix("OPUS") { return "music.note" }
        return "waveform"
    }

    /// Whether the files are lossless, so ALAC or FLAC are worth saving.
    var isLossless: Bool {
        let upper = id.uppercased()
        return upper.contains("LOSSLESS") || upper.hasPrefix("HI_RES") || upper.contains("FLAC")
    }
}

struct MornyeRepository: Identifiable, Hashable {
    let url: String
    let name: String
    let count: Int
    let error: String?
    var id: String { url }

    init(_ map: [String: Any]) {
        url = map["url"] as? String ?? ""
        name = map["name"] as? String ?? ""
        count = (map["count"] as? NSNumber)?.intValue ?? 0
        error = map["error"] as? String
    }

    /// The name, else the link without its scheme.
    var title: String {
        if !name.isEmpty { return name }
        return url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
    }
}

struct MornyeExtension: Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let summary: String
    let isEnabled: Bool
    let iconPath: String?
    let error: String?
    let searches: Bool
    let downloads: Bool
    let providesMetadata: Bool
    let providesLyrics: Bool
    let opensLinks: Bool
    let settingsCount: Int
    let hasUpdate: Bool

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        name = map["name"] as? String ?? id
        version = map["version"] as? String ?? ""
        summary = map["description"] as? String ?? ""
        isEnabled = map["enabled"] as? Bool ?? false
        iconPath = map["iconPath"] as? String
        error = map["error"] as? String
        searches = map["search"] as? Bool ?? false
        downloads = map["download"] as? Bool ?? false
        providesMetadata = map["metadata"] as? Bool ?? false
        providesLyrics = map["lyrics"] as? Bool ?? false
        opensLinks = map["links"] as? Bool ?? false
        settingsCount = (map["settingsCount"] as? NSNumber)?.intValue ?? 0
        hasUpdate = map["hasUpdate"] as? Bool ?? false
    }

    /// "Search · Download · Lyrics"
    var capabilities: String {
        [
            searches ? EchoLocalization.string("mornye_capability_search") : nil,
            downloads ? EchoLocalization.string("mornye_capability_download") : nil,
            providesMetadata ? EchoLocalization.string("mornye_capability_metadata") : nil,
            providesLyrics ? EchoLocalization.string("mornye_capability_lyrics") : nil,
            opensLinks ? EchoLocalization.string("mornye_capability_links") : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

struct MornyeCatalogEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let version: String
    let summary: String
    let iconURL: URL?
    let category: String
    let tags: [String]
    let registryURL: String
    let registryName: String
    let requiresNewerApp: Bool

    init(_ map: [String: Any]) {
        id = map["id"] as? String ?? ""
        name = map["name"] as? String ?? id
        version = map["version"] as? String ?? ""
        summary = map["description"] as? String ?? ""
        iconURL = (map["iconUrl"] as? String).flatMap(URL.init(string:))
        category = map["category"] as? String ?? ""
        tags = map["tags"] as? [String] ?? []
        registryURL = map["registryUrl"] as? String ?? ""
        registryName = map["registryName"] as? String ?? ""
        requiresNewerApp = map["requiresNewerApp"] as? Bool ?? false
    }
}

struct MornyeSettingField: Identifiable {
    let key: String
    let label: String
    let type: String
    let description: String?
    let options: [String]
    let action: String?
    let value: Any?
    var id: String { key }

    init(_ map: [String: Any]) {
        key = map["key"] as? String ?? ""
        label = map["label"] as? String ?? key
        type = (map["type"] as? String ?? "string").lowercased()
        description = map["description"] as? String
        options = map["options"] as? [String] ?? []
        action = map["action"] as? String
        value = map["value"]
    }

    var isSecret: Bool { ["password", "secret", "token"].contains(type) }
}

struct MornyeItem: Identifiable, Hashable {

    enum Kind: String { case track, album, playlist, artist }

    let kind: Kind
    let id: String
    let title: String
    let artist: String
    let album: String
    let coverURL: URL?
    let durationMs: Int
    let isExplicit: Bool
    let quality: String?
    let releaseDate: String?
    let totalTracks: Int?
    let provider: String
    /// The whole track as Mornye knows it; handed back to download it.
    let track: String?
    let previewURL: URL?
    /// Extra lines a home feed gives an item.
    let detail: String?
    let heading: String?
    let featuredCoverURL: URL?

    init(_ map: [String: Any]) {
        kind = Kind(rawValue: map["kind"] as? String ?? "") ?? .track
        id = map["id"] as? String ?? ""
        title = map["title"] as? String ?? ""
        artist = map["artist"] as? String ?? ""
        album = map["album"] as? String ?? ""
        coverURL = (map["coverUrl"] as? String).flatMap(URL.init(string:))
        durationMs = (map["durationMs"] as? NSNumber)?.intValue ?? 0
        isExplicit = map["explicit"] as? Bool ?? false
        quality = map["quality"] as? String
        releaseDate = map["releaseDate"] as? String
        totalTracks = (map["totalTracks"] as? NSNumber)?.intValue
        provider = map["provider"] as? String ?? ""
        track = map["track"] as? String
        previewURL = (map["previewUrl"] as? String).flatMap(URL.init(string:))
        detail = map["description"] as? String
        heading = map["heading"] as? String
        featuredCoverURL = (map["featuredCoverUrl"] as? String).flatMap(URL.init(string:))
    }

    /// Identifies the song in Fetch's queue.
    var key: String { "\(provider)|\(kind.rawValue)|\(id)" }

    static func == (lhs: MornyeItem, rhs: MornyeItem) -> Bool { lhs.key == rhs.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }

    var duration: String? {
        guard durationMs > 0 else { return nil }
        let seconds = durationMs / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var year: String? {
        guard let releaseDate, releaseDate.count >= 4 else { return nil }
        return String(releaseDate.prefix(4))
    }
}

struct MornyeCollection {
    let title: String
    let subtitle: String?
    let coverURL: URL?
    let tracks: [MornyeItem]
    let albums: [MornyeItem]

    init(_ map: [String: Any]) {
        title = map["title"] as? String ?? ""
        subtitle = (map["subtitle"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        coverURL = (map["coverUrl"] as? String).flatMap(URL.init(string:))
        tracks = (map["tracks"] as? [[String: Any]] ?? []).map(MornyeItem.init)
        albums = (map["albums"] as? [[String: Any]] ?? []).map(MornyeItem.init)
    }
}

enum MornyeLinkResult {
    case none
    case tracks([MornyeItem])
    case collection(kind: MornyeItem.Kind, title: String, coverURL: URL?, tracks: [MornyeItem])
    case artist(MornyeItem)

    init(_ map: [String: Any]) {
        let tracks = (map["tracks"] as? [[String: Any]] ?? []).map(MornyeItem.init)
        switch map["kind"] as? String {
        case "tracks": self = tracks.isEmpty ? .none : .tracks(tracks)
        case "album", "playlist":
            self = .collection(
                kind: map["kind"] as? String == "album" ? .album : .playlist,
                title: map["title"] as? String ?? "",
                coverURL: (map["coverUrl"] as? String).flatMap(URL.init(string:)),
                tracks: tracks
            )
        case "artist":
            self = .artist(MornyeItem([
                "kind": "artist", "id": map["id"] as? String ?? "",
                "title": map["title"] as? String ?? "", "provider": map["provider"] as? String ?? "",
            ]))
        default: self = .none
        }
    }
}

/// A song Mornye downloaded.
struct MornyeDownloadedFile: Sendable {
    let url: URL
    /// Plain or LRC lyrics, when the source had them.
    let lyrics: String?
    /// The album's animated cover (a looping video), when the source had one.
    var motionArtwork: URL? = nil
    var motionRatio: Double? = nil
}


/// Mornye's home feed: sections of songs, albums, playlists and artists.
struct MornyeHomeFeed {

    struct Section: Identifiable {
        enum Layout: String { case featured, quickPicks = "quick-picks", shelf }
        let id: Int
        let title: String
        let layout: Layout
        let items: [MornyeItem]
    }

    let provider: String?
    let providerName: String?
    let sections: [Section]

    init(_ map: [String: Any]) {
        provider = map["provider"] as? String
        providerName = map["providerName"] as? String
        sections = (map["sections"] as? [[String: Any]] ?? []).enumerated().map { index, section in
            Section(
                id: index,
                title: section["title"] as? String ?? "",
                layout: Section.Layout(rawValue: section["layout"] as? String ?? "") ?? .shelf,
                items: (section["items"] as? [[String: Any]] ?? []).map(MornyeItem.init)
            )
        }
    }
}
