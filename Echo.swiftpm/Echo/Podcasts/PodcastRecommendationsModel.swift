import Foundation
import Observation

/// Both entry points use the same recommendation policy and catalog cache.
///
/// Recommendations come from Apple's podcast charts for the device's region:
/// first the charts of the genres of the shows you saved, then the overall chart.
/// Each day, each pull to refresh and each saved show brings a fresh selection.
@MainActor @Observable
final class PodcastRecommendationsModel {
    private(set) var shows: [PodcastShow] = []
    private(set) var loading = true
    private(set) var failed = false
    var retry = 0
    private var completedTaskID: String?
    private var loadedAt: Date?

    private static var day: Int {
        Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
    }

    var taskID: String {
        let ids = PodcastStore.shared.savedShows.map(\.id).sorted().map(String.init).joined(separator: ",")
        return "\(Self.day):\(retry):\(ids)"
    }

    /// Loads again when the last selection is a few hours old (call on appear).
    func refreshIfStale() {
        guard let loadedAt, Date().timeIntervalSince(loadedAt) > 4 * 3600 else { return }
        retry += 1
    }

    /// Pull to refresh: another selection right away.
    func refresh() async {
        retry += 1
        await load()
    }

    func load() async {
        let requestID = taskID
        guard completedTaskID != requestID else { return }
        loading = shows.isEmpty
        failed = false
        let saved = PodcastStore.shared.savedShows
        let country = Locale.current.region?.identifier ?? "US"
        let seed = UInt64(truncatingIfNeeded: Self.day &* 7919 &+ retry &* 104_729)
        do {
            let picks = try await Self.recommend(saved: saved, country: country, seed: seed)
            try Task.checkCancellation()
            guard requestID == taskID else { return }
            shows = picks
            completedTaskID = requestID
            loadedAt = Date()
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            failed = shows.isEmpty
            loading = false
        }
    }

    // MARK: Policy

    nonisolated private static let count = 20
    nonisolated private static let perGenre = 6
    /// Apple's root "Podcasts" genre: every show has it.
    nonisolated private static let rootGenre = 26

    nonisolated static func recommend(saved: [PodcastShow], country: String, seed: UInt64) async throws -> [PodcastShow] {
        let catalog = PodcastCatalog.shared
        let savedIDs = Set(saved.map(\.id))

        // The genres of your shows, most frequent first.
        var weight: [Int: Int] = [:]
        if !saved.isEmpty, let info = try? await catalog.lookup(saved.prefix(60).map(\.id), country: country) {
            for item in info.values {
                for genre in item.genres where genre != rootGenre { weight[genre, default: 0] += 1 }
            }
        }
        let genres = weight.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)

        var generator = Generator(state: seed)
        var personal: [[Int]] = []
        for genre in genres {
            guard let ids = try? await catalog.chart(country: country, genre: genre, limit: 30) else { continue }
            personal.append(Array(ids.filter { !savedIDs.contains($0) }.shuffled(using: &generator).prefix(perGenre)))
        }
        let top = (try? await catalog.chart(country: country, limit: 50)) ?? []

        // Genre picks take turns, the overall chart fills up the rest.
        var picked: [Int] = []
        var seen = savedIDs
        var round = 0
        while picked.count < count, personal.contains(where: { round < $0.count }) {
            for list in personal where round < list.count && picked.count < count {
                if seen.insert(list[round]).inserted { picked.append(list[round]) }
            }
            round += 1
        }
        for id in top.filter({ !seen.contains($0) }).shuffled(using: &generator) where picked.count < count {
            seen.insert(id)
            picked.append(id)
        }

        if picked.isEmpty {
            // No chart for this region: a plain search still gives something to discover.
            return Array(try await catalog.search("podcast", country: country)
                .filter { !savedIDs.contains($0.id) }.prefix(count))
        }
        let info = try await catalog.lookup(picked, country: country)
        return picked.compactMap { info[$0]?.show }
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}
