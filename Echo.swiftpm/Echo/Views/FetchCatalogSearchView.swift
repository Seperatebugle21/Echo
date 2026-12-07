import SwiftUI

struct FetchCatalogSearchView: View {
    let provider: MusicCatalogProvider
    @State private var query = ""
    @State private var submittedQuery = ""

    var body: some View {
        List {
            FetchCatalogResults(provider: provider, query: submittedQuery)
        }
        .echoBackground()
        .navigationTitle(provider.name)
        .searchable(text: $query, prompt: Text(LocalizedStringKey(provider == .spotify
            ? "catalog_search_all" : "catalog_search_songs_albums")))
        .onSubmit(of: .search) { submittedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines) }
        .onChange(of: query) { if query.isEmpty { submittedQuery = "" } }
    }
}

/// The songs, albums and (on Spotify) artists found for `query`, as list sections.
struct FetchCatalogResults: View {
    let provider: MusicCatalogProvider
    let query: String
    @State private var results = MusicCatalogSearchResults()
    @State private var loading = false
    @State private var error: String?
    @State private var searched = false
    @State private var retry = 0

    var body: some View {
        Group {
            if loading && results.isEmpty {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .listRowBackground(Color.clear)
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    if provider == .spotify && !SpotifyManager.shared.isConnected {
                        Button("catalog_connect_spotify") { SpotifyManager.shared.connect() }
                    } else { Button("catalog_retry") { retry += 1 } }
                }
            }
            FetchResultsLayout(results: items, query: query)
            if results.isEmpty && !loading && error == nil {
                ContentUnavailableView(LocalizedStringKey(searched ? "catalog_no_search_results" : "catalog_search_discover"),
                    systemImage: "magnifyingglass", description: Text(LocalizedStringKey(provider == .spotify
                        ? "catalog_search_hint" : "catalog_search_songs_albums_hint")))
                    .listRowBackground(Color.clear)
            }
        }
        .task(id: "\(query):\(retry):\(SpotifyManager.shared.isConnected)") { await search() }
    }

    private var items: [FetchResult] {
        results.tracks.enumerated().map { FetchResult(track: $1, order: $0) }
            + results.albums.enumerated().map { FetchResult(album: $1, order: $0) }
            + results.artists.enumerated().map { FetchResult(artist: $1, order: $0) }
    }

    private func search() async {
        guard !query.isEmpty else {
            loading = false; error = nil; searched = false
            results = MusicCatalogSearchResults()
            return
        }
        loading = true
        error = nil
        do {
            let found: MusicCatalogSearchResults
            switch provider {
            case .spotify: found = try await SpotifyAPI.shared.searchCatalog(query: query)
            case .youtubeMusic: found = try await YouTubeMusicMetadata.shared.searchCatalog(query: query)
            }
            try Task.checkCancellation()
            results = MusicCatalogSearchResults(tracks: found.tracks,
                artists: provider == .spotify ? found.artists : [], albums: found.albums)
            searched = true
            loading = false
        } catch is CancellationError { }
        catch { if !Task.isCancelled { self.error = error.localizedDescription; loading = false } }
    }
}
