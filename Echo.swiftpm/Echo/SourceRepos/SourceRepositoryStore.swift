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

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let session: URLSession

    private struct Stored: Codable {
        var repositories: [SourceRepository]
        var order: [String]
        var disabled: [String]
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
        }
    }

    // MARK: - Sources

    /// Every source, in the order they are tried.
    var entries: [Entry] {
        let all = repositories.flatMap { repository in
            repository.manifest.sources.map { Entry(repository: repository, source: $0) }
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

        let repository = SourceRepository(url: url, manifest: try SourceRepositoryParser.manifest(from: data), updated: Date())
        if let index = repositories.firstIndex(where: { $0.url == url }) {
            repositories[index] = repository
        } else {
            repositories.append(repository)
        }
        save()
        return repository
    }

    private func save() {
        let stored = Stored(repositories: repositories, order: order, disabled: disabled.sorted())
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

extension SourceRepositoryStore {
    /// Lets the lyrics search ask lyrics sources, after Echo's own providers.
    nonisolated static func installLyricsLookup() {
        LyricsManager.sourceLookup = { title, artist, album, duration in
            guard let track = await SourceRepositoryStore.shared.findLyrics(
                title: title, artist: artist, album: album, duration: duration > 0 ? duration : nil)
            else { return nil }
            return LyricsManager.LyricsResponse(plainLyrics: track.lyrics, syncedLyrics: track.syncedLyrics, source: .sources)
        }
    }
}
