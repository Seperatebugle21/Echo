import Foundation
import Observation

/// The repositories the user added, which sources are on, and their order.
/// Fetch, covers and lyrics ask it for the first source that has an answer.
@MainActor
@Observable
final class SourceRepositoryStore {
    static let shared = SourceRepositoryStore()

    typealias Entry = SourceEntry

    private(set) var repositories: [SourceRepository] = []
    /// Source keys in the order they are tried; keys not listed follow in repository order.
    private(set) var order: [String] = []
    private(set) var disabled: Set<String> = []
    private(set) var refreshing: Set<String> = []
    /// Extensions installed from registries, kept when their registry is removed.
    private(set) var installed: [InstalledExtension] = []
    /// What a package check found, by `checkKey`; kept between launches.
    private(set) var checks: [String: ExtensionCheck] = [:]
    /// Registry extension ids being installed, updated or checked.
    private(set) var busy: Set<String> = []

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let session: URLSession

    private struct Stored: Codable {
        var repositories: [SourceRepository]
        var order: [String]
        var disabled: [String]
        // Added with extension registries; missing in older files.
        var installed: [InstalledExtension]?
        var checks: [String: ExtensionCheck]?
    }

    init(directory: URL? = nil, session: URLSession = .shared) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceRepositories", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("repositories.json")
        self.session = session
        if let data = try? Data(contentsOf: fileURL), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            repositories = stored.repositories
            order = stored.order
            disabled = Set(stored.disabled)
            installed = (stored.installed ?? []).map(Self.redoingDownload)
            checks = stored.checks ?? [:]
        }
    }

    /// An installed extension with downloading judged again under the current rules.
    private static func redoingDownload(_ item: InstalledExtension) -> InstalledExtension {
        guard let script = try? String(contentsOf: ExtensionFiles.script(for: item.id), encoding: .utf8) else { return item }
        var item = item
        item.compatibility = item.compatibility.redoingDownload(manifest: item.manifest, listing: item.listing, script: script)
        return item
    }

    // MARK: - Sources

    /// Every source, in the order they are tried.
    var entries: [Entry] {
        let all = repositories.flatMap { repository in
            repository.manifest.sources.map { Entry(repository: repository, source: $0) }
        } + installed.filter { !$0.compatibility.capabilities.isEmpty }.map { item in
            Entry(repository: registry(of: item), source: item.definition, installed: item)
        }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return all.enumerated().sorted { left, right in
            let l = rank[left.element.id] ?? order.count + left.offset
            let r = rank[right.element.id] ?? order.count + right.offset
            return l < r
        }.map(\.element)
    }

    func entries(for capability: SourceDefinition.Capability) -> [Entry] {
        entries.filter { isEnabled($0) && $0.source.capabilities.contains(capability) }
    }

    func isEnabled(_ entry: Entry) -> Bool { !disabled.contains(entry.id) }

    func setEnabled(_ enabled: Bool, for entry: Entry) {
        if enabled { disabled.remove(entry.id) } else { disabled.insert(entry.id) }
        save()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        var keys = entries.map(\.id)
        let moving = offsets.map { keys[$0] }
        let insertAt = destination - offsets.filter { $0 < destination }.count
        for offset in offsets.sorted(by: >) { keys.remove(at: offset) }
        keys.insert(contentsOf: moving, at: min(insertAt, keys.count))
        order = keys
        save()
    }

    // MARK: - Repositories

    /// Adds a repository by URL, or refreshes it when it is already there.
    @discardableResult
    func add(_ text: String) async throws -> SourceRepository {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        guard SourceRepositoryParser.isWebURL(trimmed), let url = URL(string: trimmed), url.host != nil else {
            throw SourceRepositoryError.invalidURL
        }
        return try await load(url)
    }

    func refresh(_ repository: SourceRepository) async throws {
        try await load(repository.url)
    }

    func refreshAll() async {
        for repository in repositories {
            try? await load(repository.url)
        }
    }

    func remove(_ repository: SourceRepository) {
        repositories.removeAll { $0.url == repository.url }
        let prefix = repository.url.absoluteString + "#"
        order.removeAll { $0.hasPrefix(prefix) }
        disabled = disabled.filter { !$0.hasPrefix(prefix) }
        save()
    }

    @discardableResult
    private func load(_ url: URL) async throws -> SourceRepository {
        refreshing.insert(url.absoluteString)
        defer { refreshing.remove(url.absoluteString) }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        do {
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw SourceRepositoryError.unreachable
            }
            data = body
        } catch let error as SourceRepositoryError {
            throw error
        } catch {
            throw SourceRepositoryError.unreachable
        }

        let repository = try SourceRegistryReader.repository(from: data, url: url)
        if let index = repositories.firstIndex(where: { $0.url == url }) {
            repositories[index] = repository
        } else {
            repositories.append(repository)
        }
        save()
        return repository
    }

    private func save() {
        let stored = Stored(repositories: repositories, order: order, disabled: disabled.sorted(),
                            installed: installed, checks: checks)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - Asking sources

    /// Search results from one source.
    func search(_ query: String, in entry: Entry) async throws -> [SourceTrack] {
        try await SourceRequester(session: session).search(entry, values: ["query": query, "title": query])
    }

    /// The best matching result that has audio, from the first source that has one.
    func findAudio(title: String, artist: String, album: String?, duration: Double? = nil) async -> SourceTrack? {
        await firstMatch(.audio, title: title, artist: artist, album: album, duration: duration) { $0.audioURL != nil }
    }

    func findArtwork(title: String, artist: String, album: String?) async -> URL? {
        await firstMatch(.artwork, title: title, artist: artist, album: album, duration: nil) { $0.artworkURL != nil }?.artworkURL
    }

    func findLyrics(title: String, artist: String, album: String?, duration: Double?) async -> SourceTrack? {
        await firstMatch(.lyrics, title: title, artist: artist, album: album, duration: duration) {
            $0.syncedLyrics != nil || $0.lyrics != nil
        }
    }

    private func firstMatch(
        _ capability: SourceDefinition.Capability,
        title: String, artist: String, album: String?, duration: Double?,
        usable: (SourceTrack) -> Bool
    ) async -> SourceTrack? {
        let requester = SourceRequester(session: session)
        let values = [
            "query": "\(artist) \(title)",
            "title": title,
            "artist": artist,
            "album": album ?? "",
            "duration": duration.map { String(Int($0.rounded())) } ?? ""
        ]
        for entry in entries(for: capability) {
            guard !Task.isCancelled else { return nil }
            if let item = entry.installed {
                if let found = await extensionMatch(capability, item, entry: entry, title: title, artist: artist,
                                                    album: album, duration: duration, usable: usable) {
                    return found
                }
                continue
            }
            guard let results = try? await requester.search(entry, values: values) else { continue }
            let ranked = SourceMatching.ranked(results, title: title, artist: artist, album: album, duration: duration)
            for candidate in ranked.prefix(3) {
                if usable(candidate) { return candidate }
                if entry.source.resolve != nil,
                   let resolved = try? await requester.resolve(candidate, in: entry), usable(resolved) {
                    return resolved
                }
            }
        }
        return nil
    }
}

// MARK: - Extensions

/// What checking a package (without installing it) found.
struct ExtensionCheck: Codable, Hashable, Sendable {
    var version: String
    /// `ExtensionCompatibility.rulesRevision` when checked; older checks are redone.
    var revision: Int?
    var compatibility: ExtensionCompatibility?
    var author: String?
    var types: [String]
    var hosts: [String]
    var error: String?
}

enum ExtensionInstallError: LocalizedError {
    case downloadFailed
    case notFound

    var errorDescription: String? {
        switch self {
        case .downloadFailed: return String(localized: "extensions_error_download")
        case .notFound: return String(localized: "extensions_error_not_found")
        }
    }
}

extension SourceRepositoryStore {
    static let maximumPackageSize = 20_000_000

    func checkKey(_ listing: RegistryExtension, in repository: SourceRepository) -> String {
        "\(repository.url.absoluteString)#\(listing.id)@\(listing.version)"
    }

    func check(for listing: RegistryExtension, in repository: SourceRepository) -> ExtensionCheck? {
        checks[checkKey(listing, in: repository)].flatMap { $0.revision == ExtensionCompatibility.rulesRevision ? $0 : nil }
    }

    func installedExtension(_ id: String) -> InstalledExtension? {
        installed.first { $0.id == id }
    }

    /// The registry an installed extension came from, or a stand-in when it was removed.
    func registry(of item: InstalledExtension) -> SourceRepository {
        if let url = item.registryURL, let repository = repositories.first(where: { $0.url == url }) { return repository }
        let url = item.registryURL ?? URL(string: "extension://\(item.id)")!
        let manifest = SourceRepositoryManifest(echoSources: SourceRepositoryParser.supportedVersion, name: item.registryName,
                                                author: nil, description: nil, homepage: nil, sources: [])
        return SourceRepository(url: url, manifest: manifest, updated: item.installed, format: .extensionRegistry, extensions: nil)
    }

    /// A newer version in the registry the extension came from (or any registry listing it).
    func availableUpdate(for item: InstalledExtension) -> (RegistryExtension, SourceRepository)? {
        let candidates = repositories.filter { $0.url == item.registryURL } + repositories.filter { $0.url != item.registryURL }
        for repository in candidates {
            if let listing = repository.extensions?.first(where: { $0.id == item.id }),
               ExtensionVersion.isNewer(listing.version, than: item.version) {
                return (listing, repository)
            }
        }
        return nil
    }

    var updatesAvailable: Int { installed.filter { availableUpdate(for: $0) != nil }.count }

    /// Downloads a listing's package. Registries often replace a package at the same URL
    /// with each release, so a checksum that no longer matches usually means the saved
    /// registry is older than the package: the registry is reloaded and the package fetched
    /// again for its current listing (also past a CDN copy that is still the old file).
    private func fetchPackage(_ listing: RegistryExtension,
                              in repository: SourceRepository) async throws -> (ExtensionPackage, RegistryExtension) {
        do {
            return (try await downloadPackage(listing), listing)
        } catch ExtensionPackage.PackageError.checksumMismatch {
            let reloaded = try? await load(repository.url)
            let current = reloaded?.extensions?.first { $0.id == listing.id } ?? listing
            if current.sha256 != listing.sha256,
               let package = try? await downloadPackage(current) {
                return (package, current)
            }
            return (try await downloadPackage(current, bypassingCaches: true), current)
        }
    }

    private func downloadPackage(_ listing: RegistryExtension, bypassingCaches: Bool = false) async throws -> ExtensionPackage {
        var address = listing.downloadURL
        if bypassingCaches, var parts = URLComponents(url: address, resolvingAgainstBaseURL: false) {
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "echo", value: String(Int(Date().timeIntervalSince1970)))]
            address = parts.url ?? address
        }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("application/zip, application/octet-stream", forHTTPHeaderField: "Accept")
        let data: Data
        do {
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  body.count <= Self.maximumPackageSize else { throw ExtensionInstallError.downloadFailed }
            data = body
        } catch let error as ExtensionInstallError {
            throw error
        } catch {
            throw ExtensionInstallError.downloadFailed
        }
        let archive = data
        let checksum = listing.sha256
        return try await Task.detached { try ExtensionPackage(archive: archive, expectedSHA256: checksum) }.value
    }

    static let probeQuery = "Daft Punk"

    /// Loads the script once to see which functions it registers. When the extension asks
    /// for runtime features Echo lacks, a real search shows whether searching works without them.
    nonisolated static func assess(_ package: ExtensionPackage, listing: RegistryExtension,
                                   configuration: URLSessionConfiguration? = nil) async -> ExtensionCompatibility {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ExtensionCheck-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            let runtime = try ExtensionRuntime(id: listing.id, manifest: package.manifest, script: package.script,
                                               allowsFiles: false, directory: scratch, configuration: configuration)
            let first = ExtensionCompatibility.assess(manifest: package.manifest, listing: listing, script: package.script,
                                                      exports: runtime.exports)
            guard !ExtensionCompatibility.missingFeatures(of: package.manifest).isEmpty,
                  first.features.contains(.search) else { return first }
            let probe = await probeSearch(runtime, manifest: package.manifest)
            return ExtensionCompatibility.assess(manifest: package.manifest, listing: listing, script: package.script,
                                                 exports: runtime.exports, probe: probe)
        } catch {
            return ExtensionCompatibility.assess(manifest: package.manifest, listing: listing, script: package.script,
                                                 exports: nil, loadError: error.localizedDescription)
        }
    }

    private nonisolated static func probeSearch(_ runtime: ExtensionRuntime,
                                                manifest: ExtensionManifest) async -> ExtensionCompatibility.Probe {
        do {
            if runtime.has("initialize") {
                _ = try await runtime.call("initialize", [ExtensionSettings.defaults(of: manifest)], timeout: 20)
            }
            let answer: Any?
            if runtime.has("customSearch") {
                answer = try await runtime.call("customSearch", [probeQuery, ["limit": 5, "offset": 0]], timeout: 30)
            } else {
                answer = try await runtime.call("searchTracks", [probeQuery, 5], timeout: 30)
            }
            if let failure = ExtensionResults.failure(in: answer) { return .failed(failure) }
            let count = ExtensionResults.items(in: answer, sourceKey: "probe").count
            if count > 0 { return .worked(count) }
            // An extension that catches its own error logs it and answers with nothing.
            if let error = runtime.log.last(where: { $0.level == "error" }) { return .failed(error.message) }
            return .empty
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Downloads a package and reports what it would do in Echo, without installing it.
    @discardableResult
    func check(_ listing: RegistryExtension, in repository: SourceRepository) async -> ExtensionCheck {
        busy.insert(listing.id)
        defer { busy.remove(listing.id) }
        var result = ExtensionCheck(version: listing.version, revision: ExtensionCompatibility.rulesRevision,
                                    compatibility: nil, author: nil, types: [], hosts: [])
        var checked = listing
        do {
            let (package, current) = try await fetchPackage(listing, in: repository)
            checked = current
            result.version = current.version
            result.compatibility = await Self.assess(package, listing: current)
            result.author = package.manifest.author
            result.types = package.manifest.types
            result.hosts = package.manifest.permissions?.network ?? []
        } catch {
            result.error = error.localizedDescription
        }
        checks[checkKey(checked, in: repository)] = result
        save()
        return result
    }

    /// Checks every extension of a registry that was not checked at its current version,
    /// or whose last check could not read the package (a network error, a registry being updated).
    func checkAll(in repository: SourceRepository) async {
        for listing in repository.extensions ?? [] where check(for: listing, in: repository)?.compatibility == nil {
            guard !Task.isCancelled else { return }
            await check(listing, in: repository)
        }
    }

    /// Installs (or updates) an extension, also when the check found it not compatible:
    /// the check is kept with it, and only what works is used (downloads follow `ExtensionDownloadPolicy`).
    @discardableResult
    func install(_ listing: RegistryExtension, from repository: SourceRepository) async throws -> InstalledExtension {
        busy.insert(listing.id)
        defer { busy.remove(listing.id) }
        let (package, current) = try await fetchPackage(listing, in: repository)
        let compatibility = await Self.assess(package, listing: current)
        checks[checkKey(current, in: repository)] = ExtensionCheck(
            version: current.version, revision: ExtensionCompatibility.rulesRevision, compatibility: compatibility, author: package.manifest.author,
            types: package.manifest.types, hosts: package.manifest.permissions?.network ?? [])
        await ExtensionHost.shared.stop(current.id)
        let folder = ExtensionFiles.directory(for: current.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Settings and storage stay; the package files are replaced.
        try Data(package.script.utf8).write(to: ExtensionFiles.script(for: current.id), options: .atomic)
        try JSONEncoder().encode(package.manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
        if let icon = package.icon {
            try? icon.write(to: ExtensionFiles.icon(for: current.id), options: .atomic)
        }

        let item = InstalledExtension(
            id: current.id, registryURL: repository.url, registryName: repository.manifest.name, listing: current,
            manifest: package.manifest, installed: Date(), compatibility: compatibility)
        if let index = installed.firstIndex(where: { $0.id == item.id }) {
            installed[index] = item
        } else {
            installed.append(item)
        }
        save()
        return item
    }

    func update(_ item: InstalledExtension) async throws {
        guard let update = availableUpdate(for: item) else { throw ExtensionInstallError.notFound }
        try await install(update.0, from: update.1)
    }

    func updateAll() async {
        for item in installed {
            try? await update(item)
        }
    }

    /// Removes the extension with its settings, storage and Keychain entries.
    func uninstall(_ item: InstalledExtension) async {
        await ExtensionHost.shared.stop(item.id)
        try? FileManager.default.removeItem(at: ExtensionFiles.directory(for: item.id))
        ExtensionSecrets.deleteAll(extension: item.id)
        installed.removeAll { $0.id == item.id }
        let key = "extension:\(item.id)"
        order.removeAll { $0 == key }
        disabled.remove(key)
        save()
    }

    /// Restarts the extension so it reads changed settings.
    func settingsChanged(_ item: InstalledExtension) async {
        await ExtensionHost.shared.stop(item.id)
    }

    func entry(for item: InstalledExtension) -> Entry {
        Entry(repository: registry(of: item), source: item.definition, installed: item)
    }

    fileprivate func extensionMatch(
        _ capability: SourceDefinition.Capability, _ item: InstalledExtension, entry: Entry,
        title: String, artist: String, album: String?, duration: Double?,
        usable: (SourceTrack) -> Bool
    ) async -> SourceTrack? {
        guard ExtensionSettings.missing(for: item).isEmpty else { return nil }
        let host = ExtensionHost.shared
        if capability == .lyrics {
            guard let found = try? await host.lyrics(item, title: title, artist: artist, album: album,
                                                     duration: duration, sourceKey: entry.id) else { return nil }
            return usable(found) ? found : nil
        }
        guard let results = try? await host.searchTracks(item, query: "\(artist) \(title)", sourceKey: entry.id) else {
            return nil
        }
        let ranked = SourceMatching.ranked(results, title: title, artist: artist, album: album, duration: duration)
        for candidate in ranked.prefix(3) {
            if capability == .audio {
                if let resolved = try? await host.resolveAudio(candidate, in: item), usable(resolved) { return resolved }
            } else if usable(candidate) {
                return candidate
            }
        }
        return nil
    }
}
