import SwiftUI

// ============================================================
// MARK: - Fetch: songs you'll probably like
// ============================================================
//
// A mix of two ideas. Like Mornye, it asks the source for songs related to
// what you listen to (new artists too). Like Spotify, it ranks them with the
// on-device taste model and fills up with more from artists you like lately.

enum FetchSuggestion: Identifiable, Hashable {
    case mornye(MornyeItem)
    case catalog(OnlineMusicTrack)

    var id: String {
        switch self {
        case .mornye(let item): "m:" + item.id
        case .catalog(let track): "c:" + track.id
        }
    }
    var title: String {
        switch self {
        case .mornye(let item): item.title
        case .catalog(let track): track.title
        }
    }
    var artist: String {
        switch self {
        case .mornye(let item): item.artist
        case .catalog(let track): track.artistName
        }
    }
    var key: String { EchoTaste.trackKey(title: title, artist: artist) }
}

@MainActor @Observable
final class FetchSuggestionStore {
    static let shared = FetchSuggestionStore()

    private(set) var items: [FetchSuggestion] = []
    private(set) var loading = false
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var credited: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?

    private init() {}

    /// Library songs that describe the listener best: recent taste first,
    /// favorites and finished songs next, one per artist.
    private func seeds(limit: Int) -> [Song] {
        let library = MusicLibraryManager.shared
        let taste = EchoTaste.shared
        let favorites = Set(library.favoriteSongIDs)
        let learning = RecommendationManager.shared.learningData
        let now = Date()
        let blocked = taste.blocked(at: now)
        let scored = library.songs.compactMap { song -> (Song, Double)? in
            guard song.podcastEpisodeID == nil, !blocked.contains(song.id), !song.artist.isEmpty else { return nil }
            let data = learning[song.id]
            var score = taste.score(for: song, at: now) * 3
            if favorites.contains(song.id) { score += 4 }
            score += Double(min(10, data?.completionCount ?? 0)) * 0.5
            if let last = data?.lastStartedAt ?? song.lastPlayed {
                score += max(0, 3 - now.timeIntervalSince(last) / (10 * 86400))
            }
            score += Double.random(in: 0..<1.5)
            return score > 0.5 ? (song, score) : nil
        }
        var seen: Set<String> = [], result: [Song] = []
        for (song, _) in scored.sorted(by: { $0.1 > $1.1 }) where seen.insert(EchoTaste.key(song.artist)).inserted {
            result.append(song)
            if result.count == limit { break }
        }
        return result
    }

    private func isOwned(_ suggestion: FetchSuggestion) -> Bool {
        switch suggestion {
        case .mornye(let item):
            let state = MornyeFetchQueue.state(of: item)
            return state == .inLibrary || state == .done
        case .catalog(let track):
            return CatalogDownloads.shared.localSong(track) != nil
        }
    }

    private func isQueued(_ suggestion: FetchSuggestion) -> Bool {
        switch suggestion {
        case .mornye(let item):
            if case .available = MornyeFetchQueue.state(of: item) { return false }
            return true
        case .catalog(let track):
            return CatalogDownloads.shared.statusKey(track) != nil
        }
    }

    func load(force: Bool = false) {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 6 * 3600, !items.isEmpty { return }
        guard task == nil else { return }
        if force { round += 1 }
        loading = true
        let seeds = seeds(limit: 8)
        let round = round
        task = Task { [weak self] in
            let found = await Self.fetch(seeds: seeds, round: round)
            guard let self else { return }
            self.apply(found)
            self.loading = false
            self.loadedAt = Date()
            self.task = nil
        }
    }

    private static func fetch(seeds: [Song], round: Int) async -> [FetchSuggestion] {
        guard !seeds.isEmpty else { return [] }
        async let related = relatedSuggestions(seeds: seeds, round: round)
        async let familiar = familiarSuggestions(seeds: seeds)
        let (fromSource, fromArtists) = await (related, familiar)
        // Two related songs for every one from a familiar artist.
        var mixed: [FetchSuggestion] = [], index = 0, artistIndex = 0
        while index < fromSource.count || artistIndex < fromArtists.count {
            for _ in 0..<2 where index < fromSource.count { mixed.append(fromSource[index]); index += 1 }
            if artistIndex < fromArtists.count { mixed.append(fromArtists[artistIndex]); artistIndex += 1 }
        }
        return mixed
    }

    /// Mornye's way: related songs from the source, new artists included.
    private static func relatedSuggestions(seeds: [Song], round: Int) async -> [FetchSuggestion] {
        guard MornyePresenter.isIncluded else { return [] }
        let items = (try? await MornyeDownloader.shared.suggest(seeds: seeds, round: round, limit: 30)) ?? []
        return items.filter { $0.kind == .track }.map(FetchSuggestion.mornye)
    }

    /// More from the artists you like most lately.
    private static func familiarSuggestions(seeds: [Song]) async -> [FetchSuggestion] {
        var tracks: [FetchSuggestion] = []
        for song in seeds.prefix(3) {
            guard let results = try? await YouTubeMusicMetadata.shared.searchCatalog(query: song.artist) else { continue }
            let artist = EchoTaste.key(song.artist)
            tracks += results.tracks
                .filter {
                    let other = EchoTaste.key($0.artistName)
                    return !other.isEmpty && (other.contains(artist) || artist.contains(other))
                }
                .prefix(6)
                .map(FetchSuggestion.catalog)
        }
        return tracks
    }

    private func apply(_ found: [FetchSuggestion]) {
        let taste = EchoTaste.shared
        var seen: Set<String> = [], perArtist: [String: Int] = [:]
        var ranked: [(FetchSuggestion, Double)] = []
        for (position, suggestion) in found.enumerated() {
            guard seen.insert(suggestion.key).inserted,
                  !taste.isHidden(title: suggestion.title, artist: suggestion.artist),
                  !isOwned(suggestion), !isQueued(suggestion) else { continue }
            let score = taste.score(title: suggestion.title, artist: suggestion.artist) - Double(position) * 0.08
            ranked.append((suggestion, score))
        }
        ranked.sort { $0.1 > $1.1 }
        var result: [FetchSuggestion] = []
        for (suggestion, _) in ranked {
            let artist = EchoTaste.key(suggestion.artist)
            guard perArtist[artist, default: 0] < 2 else { continue }
            perArtist[artist, default: 0] += 1
            result.append(suggestion)
            if result.count == 15 { break }
        }
        items = result
    }

    /// A suggestion that made it into the library tells the taste model it was right.
    func creditDownloads() {
        for suggestion in items where !credited.contains(suggestion.key) && isOwned(suggestion) {
            credited.insert(suggestion.key)
            EchoTaste.shared.recordDownloaded(title: suggestion.title, artist: suggestion.artist)
        }
    }

    func hide(_ suggestion: FetchSuggestion) {
        EchoTaste.shared.hide(title: suggestion.title, artist: suggestion.artist)
        withAnimation(.snappy) { items.removeAll { $0.id == suggestion.id } }
    }
}

/// "Misschien vind je dit leuk" on the Fetch home.
struct FetchSuggestionSection: View {
    @State private var store = FetchSuggestionStore.shared
    @State private var library = MusicLibraryManager.shared
    @State private var choices: MornyeDownloadRequest?
    @State private var result: String?
    @Environment(\.mornyeAskDownload) private var ask
    private let downloads = CatalogDownloads.shared

    var body: some View {
        Group {
            if !store.items.isEmpty || store.loading {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("fetch_suggestions_title")
                                .font(.title3.bold())
                            Text("fetch_suggestions_detail")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button {
                            store.load(force: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.body.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                        .disabled(store.loading)
                        .accessibilityLabel(Text("fetch_suggestions_refresh"))
                    }
                    .padding(.horizontal)

                    if store.items.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(store.items.prefix(10)) { suggestion in
                                row(suggestion)
                                    .padding(.horizontal)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            store.hide(suggestion)
                                        } label: {
                                            Label("taste_not_interested", systemImage: "hand.thumbsdown")
                                        }
                                    }
                            }
                        }
                        .opacity(store.loading ? 0.5 : 1)
                        .animation(.snappy, value: store.items.map(\.id))
                    }
                }
            }
        }
        .task { store.load() }
        .onChange(of: library.songRevision) { store.creditDownloads() }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .alert("catalog_download_result_title", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("catalog_done", role: .cancel) { result = nil }
        } message: { Text(result ?? "") }
    }

    @ViewBuilder
    private func row(_ suggestion: FetchSuggestion) -> some View {
        switch suggestion {
        case .mornye(let item):
            MornyeTrackRow(track: item)
        case .catalog(let track):
            CatalogTrackRow(track: track) { download(track) }
        }
    }

    private func download(_ track: OnlineMusicTrack) {
        FetchDownloadChoice.gate(
            title: track.title,
            subtitle: track.artistName,
            coverURL: track.artworkURL,
            count: max(downloads.pending([track]).count, 1),
            ask: ask ?? { choices = $0 }
        ) {
            let outcome = await downloads.enqueue([track])
            if outcome.failed > 0 { result = outcome.message }
        }
    }
}
