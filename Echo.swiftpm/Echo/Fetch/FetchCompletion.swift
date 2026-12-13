import SwiftUI

// ============================================================
// MARK: - Finding more of an artist or album
// ============================================================
//
// From an artist or album in the library: the source Fetch searches in
// looks for it, the best match comes first and large, and a menu in the
// header switches the source for this screen only.

struct FetchCompletionView: View {

    enum Target {
        case artist(name: String)
        case album(title: String, artist: String)

        var query: String {
            switch self {
            case .artist(let name): name
            case .album(let title, let artist): "\(title) \(artist)"
            }
        }

        var title: String {
            switch self {
            case .artist(let name): name
            case .album(let title, _): title
            }
        }
    }

    let target: Target

    /// Picked on this screen; Fetch's own source until then.
    @State private var chosenSource: FetchSearchSource?
    @State private var results: [FetchResult] = []
    @State private var loading = false
    @State private var error: String?
    @State private var retry = 0
    @State private var librarySongs: [Song] = []

    @State private var spotify = SpotifyManager.shared
    @State private var sourceStore = SourceRepositoryStore.shared
    @State private var mornye = MornyeDownloader.shared

    private var source: FetchSearchSource { chosenSource ?? .preferred }

    private var isArtist: Bool {
        if case .artist = target { return true }
        return false
    }

    /// Sources searched here with their own result list.
    private var searchesItself: Bool {
        switch source {
        case .spotify, .youtubeMusic, .mornye: true
        default: false
        }
    }

    var body: some View {
        List {
            Section {
                header
                    .fetchHeaderRow()
            }

            if searchesItself {
                ownResults
            } else {
                FetchSearchResults(source: source, query: target.query)
                    .id(source)
            }
        }
        .echoBackground()
        .navigationTitle(LocalizedStringKey(isArtist ? "artist_find_online" : "album_find_missing"))
        .navigationBarTitleDisplayMode(.inline)
        .mornyeDownloadPrompt()
        .task { loadLibrarySongs() }
        .task(id: "\(source.storageKey)|\(retry)|\(spotify.isConnected)") {
            guard searchesItself else { return }
            await search()
        }
        .onDisappear { FetchPreviewPlayer.shared.stop() }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 14) {
            Group {
                if isArtist {
                    ArtistArtworkView(songs: librarySongs)
                        .frame(width: 128, height: 128)
                        .clipShape(Circle())
                } else if let song = librarySongs.first {
                    SongArtworkView(song: song, cornerRadius: 20)
                        .frame(width: 150, height: 150)
                } else {
                    FetchCoverView(url: nil, symbol: "square.stack.fill", size: 150, cornerRadius: 20)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)

            VStack(spacing: 4) {
                Text(target.title)
                    .font(EchoDesign.sectionFont)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if case .album(_, let artist) = target, !artist.isEmpty {
                    Text(artist)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                if !librarySongs.isEmpty {
                    Text(String(format: EchoLocalization.string("fetch_completion_in_library"), librarySongs.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Text(LocalizedStringKey(isArtist ? "artist_online_hint" : "album_complete_hint"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            FetchSourceMenu(
                selection: Binding(get: { source }, set: { chosenSource = $0 }),
                sources: sources
            )
        }
        .frame(maxWidth: .infinity)
    }

    private var sources: [FetchSearchSource] {
        _ = spotify.isConnected
        _ = sourceStore.entries.count
        _ = mornye.overview?.searchProviders.count
        return FetchSearchSource.available
    }

    // MARK: Results

    @ViewBuilder
    private var ownResults: some View {
        let ranked = rankedResults
        if loading && results.isEmpty {
            Section {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowBackground(Color.clear)
            }
        }
        if let error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
                if source == .spotify && !spotify.isConnected {
                    Button("catalog_connect_spotify") { spotify.connect() }
                } else {
                    Button("catalog_retry") { retry += 1 }
                }
            }
        }
        if let best = ranked.first {
            Section {
                NavigationLink { destination(best) } label: { FetchCompletionCard(result: best, large: true) }
                    .buttonStyle(HomePressStyle())
                    .padding(.horizontal, 16)
                    .fetchResultRow()
            } header: {
                Text("fetch_best_match")
            }
        }
        if ranked.count > 1 {
            Section {
                ForEach(ranked.dropFirst()) { result in
                    NavigationLink { destination(result) } label: { FetchCompletionCard(result: result, large: false) }
                }
            } header: {
                Text("fetch_other_results")
            }
        }
        if ranked.isEmpty, !loading, error == nil {
            ContentUnavailableView(
                LocalizedStringKey(isArtist ? "artist_no_matching_catalog" : "fetch_completion_no_album"),
                systemImage: "magnifyingglass",
                description: Text("fetch_completion_try_other")
            )
            .listRowBackground(Color.clear)
        }
    }

    /// Exact names first, then what the source put first.
    private var rankedResults: [FetchResult] {
        let wantedTitle = FetchRanking.plain(target.title)
        let wantedArtist: String = {
            if case .album(_, let artist) = target { return FetchRanking.plain(artist) }
            return ""
        }()
        func score(_ result: FetchResult) -> Int {
            let title = FetchRanking.plain(result.title)
            var score = 0
            if title == wantedTitle { score += 100 } else if title.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(title) { score += 60 }
            if !wantedArtist.isEmpty {
                let artist = FetchRanking.plain(result.artist)
                if artist.contains(wantedArtist) || wantedArtist.contains(artist) { score += 40 }
            }
            return score - result.order
        }
        return results.sorted { score($0) > score($1) }
    }

    @ViewBuilder
    private func destination(_ result: FetchResult) -> some View {
        switch (result.payload, target) {
        case (.catalogAlbum(let album), .album(let title, let artist)):
            OnlineAlbumDetailView(album: album, showsFavoriteAction: false,
                                  destinationAlbum: LibraryAlbumDestination(name: title, artist: artist))
        case (.mornye(let item), .album(let title, let artist)) where item.kind == .album:
            // Mornye albums complete the library album too, as the other sources do.
            MornyeCollectionView(item: item, destinationAlbum: LibraryAlbumDestination(name: title, artist: artist))
        default:
            FetchResultDestination(result: result)
        }
    }

    // MARK: Loading

    private func loadLibrarySongs() {
        let library = MusicLibraryManager.shared
        switch target {
        case .artist(let name):
            librarySongs = library.artistGroupsByID[ArtistCredits.key(name)]?.songs ?? []
        case .album(let title, let artist):
            let album = LibraryAlbumDestination(name: title, artist: artist)
            librarySongs = library.songs.filter { LibraryAlbums.contains($0, in: album) }
        }
    }

    private func search() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            let found: [FetchResult]
            switch (source, target) {
            case (.spotify, .artist(let name)):
                found = try await SpotifyAPI.shared.searchCatalog(query: name).artists
                    .enumerated().map { FetchResult(artist: $1, order: $0) }
            case (.youtubeMusic, .artist(let name)):
                found = try await YouTubeMusicMetadata.shared.searchArtists(query: name)
                    .enumerated().map { FetchResult(artist: $1, order: $0) }
            case (.spotify, .album):
                found = try await SpotifyAPI.shared.searchCatalog(query: target.query).albums
                    .enumerated().map { FetchResult(album: $1, order: $0) }
            case (.youtubeMusic, .album):
                found = try await YouTubeMusicMetadata.shared.searchAlbums(query: target.query)
                    .enumerated().map { FetchResult(album: $1, order: $0) }
            case (.mornye(let provider), _):
                let kind: MornyeItem.Kind = isArtist ? .artist : .album
                found = try await mornye.search(target.query, provider: provider, filter: nil)
                    .filter { $0.kind == kind }
                    .enumerated().map { FetchResult(mornye: $1, order: $0) }
            default:
                found = []
            }
            try Task.checkCancellation()
            withAnimation(.snappy) { results = found }
        } catch is CancellationError {
            return
        } catch {
            results = []
            self.error = error.localizedDescription
        }
    }
}

/// A found artist or album; the best match is shown large.
private struct FetchCompletionCard: View {
    let result: FetchResult
    let large: Bool

    var body: some View {
        HStack(spacing: large ? 16 : 12) {
            FetchResultCover(result: result, size: large ? 96 : 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(result.title)
                    .font(large ? .title3.bold() : .headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if large {
                    Label("fetch_completion_open", systemImage: "arrow.right.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(large ? 14 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if large {
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Picks where to search, for this screen only.
struct FetchSourceMenu: View {
    @Binding var selection: FetchSearchSource
    let sources: [FetchSearchSource]

    var body: some View {
        Menu {
            Picker(selection: $selection) {
                ForEach(sources) { source in
                    Label(source.name, systemImage: source.systemImage).tag(source)
                }
            } label: {
                Text("fetch_search_source_here")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selection.systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(selection.tint)
                Text(String(format: EchoLocalization.string("fetch_searching_in"), selection.name))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
