import SwiftUI
import UIKit

// ============================================================
// MARK: - Where Fetch searches
// ============================================================

/// A place Fetch's search field can look in.
enum FetchSearchSource: Hashable, Identifiable {
    case spotify
    case youtubeMusic
    case mornye
    case musicBrainz
    /// A search source from an added repository, by its entry id.
    case source(String)

    var id: String { storageKey }

    /// How the choice is saved.
    var storageKey: String {
        switch self {
        case .spotify: "spotify"
        case .youtubeMusic: "youtubeMusic"
        case .mornye: "mornye"
        case .musicBrainz: "musicBrainz"
        case .source(let id): "source:\(id)"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "spotify": self = .spotify
        case "youtubeMusic": self = .youtubeMusic
        case "mornye": self = .mornye
        case "musicBrainz": self = .musicBrainz
        default:
            guard storageKey.hasPrefix("source:") else { return nil }
            self = .source(String(storageKey.dropFirst(7)))
        }
    }

    @MainActor
    var name: String {
        switch self {
        case .spotify: "Spotify"
        case .youtubeMusic: "YouTube Music"
        case .mornye: "Mornye"
        case .musicBrainz: "MusicBrainz"
        case .source(let id): SourceRepositoryStore.shared.entries(for: .search).first { $0.id == id }?.source.name ?? id
        }
    }

    var systemImage: String {
        switch self {
        case .spotify: "music.note"
        case .youtubeMusic: "play.rectangle.fill"
        case .mornye: "waveform"
        case .musicBrainz: "music.note.list"
        case .source: "puzzlepiece.extension.fill"
        }
    }

    var tint: Color {
        switch self {
        case .spotify: .green
        case .youtubeMusic: .red
        case .mornye: .pink
        case .musicBrainz: .purple
        case .source: .indigo
        }
    }

    /// The key under which the default is saved; empty means automatic.
    static let defaultKey = "fetch.defaultSearchSource"

    /// Spotify when it is connected, else YouTube Music, unless another
    /// default was chosen in Fetch's options.
    @MainActor
    static var preferred: FetchSearchSource {
        let stored = UserDefaults.standard.string(forKey: defaultKey) ?? ""
        if let chosen = FetchSearchSource(storageKey: stored), available.contains(chosen) { return chosen }
        return SpotifyManager.shared.isConnected ? .spotify : .youtubeMusic
    }

    /// Every place that can search right now, in the order they are shown.
    @MainActor
    static var available: [FetchSearchSource] {
        var sources: [FetchSearchSource] = []
        if SpotifyManager.shared.isConnected { sources.append(.spotify) }
        sources.append(.youtubeMusic)
        if MornyePresenter.isIncluded { sources.append(.mornye) }
        sources += SourceRepositoryStore.shared.entries(for: .search).map { .source($0.id) }
        sources.append(.musicBrainz)
        return sources
    }
}


// ============================================================
// MARK: - Source picker
// ============================================================

/// The row of places to search in, under the search field.
struct FetchSourcePicker: View {
    @Binding var selection: FetchSearchSource
    let sources: [FetchSearchSource]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sources) { source in
                        let selected = source == selection
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { selection = source }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: source.systemImage)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selected ? Color.white : source.tint)
                                Text(verbatim: source.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(
                                selected ? AnyShapeStyle(source.tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.06)),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .id(source)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 2)
            }
            .sensoryFeedback(.selection, trigger: selection)
            .onAppear { proxy.scrollTo(selection) }
        }
    }
}


// ============================================================
// MARK: - Results
// ============================================================

/// What the chosen place finds for `query`, as list sections.
struct FetchSearchResults: View {
    let source: FetchSearchSource
    let query: String

    var body: some View {
        switch source {
        case .spotify:
            FetchCatalogResults(provider: .spotify, query: query)
        case .youtubeMusic:
            FetchCatalogResults(provider: .youtubeMusic, query: query)
        case .mornye:
            MornyeSearchResults(query: query)
        case .musicBrainz:
            MusicBrainzSearchResults(query: query)
        case .source(let id):
            if let entry = SourceRepositoryStore.shared.entries(for: .search).first(where: { $0.id == id }) {
                SourceSearchResults(entry: entry, query: query)
            } else {
                ContentUnavailableView("catalog_no_search_results", systemImage: "magnifyingglass")
            }
        }
    }
}

/// Mornye's search, with its own filters (songs, albums, …).
struct MornyeSearchResults: View {
    let query: String
    @State private var downloader = MornyeDownloader.shared
    @State private var filter: String?
    @State private var results: [MornyeItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var retry = 0

    private var provider: MornyeSearchProvider? {
        let providers = downloader.overview?.searchProviders ?? []
        return providers.first { $0.id == downloader.overview?.searchProvider } ?? providers.first
    }

    var body: some View {
        Group {
            if let filters = provider?.filters, !filters.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip(nil, label: EchoLocalization.string("mornye_filter_all"))
                            ForEach(filters) { chip($0.id, label: $0.label) }
                        }
                        .padding(.horizontal, 16)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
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
                    Button("catalog_retry") { retry += 1 }
                }
            }
            MornyeResultSections(results: results)
            if results.isEmpty, !loading, error == nil {
                ContentUnavailableView(
                    LocalizedStringKey(query.isEmpty ? "catalog_search_discover" : "catalog_no_search_results"),
                    systemImage: "magnifyingglass",
                    description: Text(provider.map { String(format: EchoLocalization.string("mornye_search_via"), $0.name) } ?? "")
                )
                .listRowBackground(Color.clear)
            }
        }
        .animation(.snappy(duration: 0.25), value: results.map(\.key))
        .task(id: "\(query)|\(filter ?? "")|\(retry)|\(downloader.overview?.searchProvider ?? "")") { await search() }
    }

    private func chip(_ id: String?, label: String) -> some View {
        let selected = filter == id
        return Button {
            withAnimation(.snappy) { filter = id }
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func search() async {
        if downloader.overview == nil { try? await downloader.loadOverview() }
        guard !query.isEmpty else { results = []; error = nil; loading = false; return }
        loading = true
        error = nil
        do {
            let found = try await downloader.search(query, provider: provider?.id, filter: filter)
            try Task.checkCancellation()
            results = found
        } catch is CancellationError {
            return
        } catch {
            results = []
            self.error = error.localizedDescription
        }
        loading = false
    }
}

/// MusicBrainz's songs for `query`.
struct MusicBrainzSearchResults: View {
    let query: String
    @State private var results: [MusicBrainzTrack] = []
    @State private var loading = false
    @State private var error: String?
    @State private var selected: MusicBrainzTrack?
    @State private var retry = 0

    var body: some View {
        Group {
            if loading {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .listRowBackground(Color.clear)
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("catalog_retry") { retry += 1 }
                }
            }
            if !results.isEmpty {
                Section("catalog_songs") {
                    ForEach(results) { track in
                        Button { selected = track } label: { MusicBrainzTrackRow(track: track) }
                            .buttonStyle(.plain)
                    }
                }
            } else if !loading, error == nil {
                ContentUnavailableView(
                    LocalizedStringKey(query.isEmpty ? "catalog_search_discover" : "catalog_no_search_results"),
                    systemImage: "magnifyingglass",
                    description: Text("musicbrainzsearchview_intro_description")
                )
                .listRowBackground(Color.clear)
            }
        }
        .sheet(item: $selected) { track in
            SpotifyTrackDetailView(
                track: track.echoTrack,
                onClose: { selected = nil },
                onViewDownloads: {
                    selected = nil
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .echoOpenFetchDownloads, object: nil)
                    }
                }
            )
        }
        .task(id: "\(query)|\(retry)") { await search() }
    }

    private func search() async {
        guard !query.isEmpty else { results = []; error = nil; loading = false; return }
        loading = true
        error = nil
        do {
            let found = try await MusicBrainzAPI.shared.searchTracks(query: query, limit: 30)
            try Task.checkCancellation()
            results = found
        } catch is CancellationError {
            return
        } catch {
            results = []
            self.error = error.localizedDescription
        }
        loading = false
    }
}


// ============================================================
// MARK: - Links
// ============================================================

/// A pasted link, opened: Echo's own preview for Spotify and YouTube
/// links, Mornye's for the services its extensions know.
enum FetchLinkResult: Identifiable {
    case content(FetchURLResolvedContent)
    case mornye(MornyeLinkDestination)

    var id: String {
        switch self {
        case .content(let content): "content-\(content.id)"
        case .mornye(let destination): "mornye-\(destination.id)"
        }
    }
}

@MainActor
enum FetchLinkOpener {

    /// Whether the text looks like a link rather than a search.
    static func isLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), trimmed.count > 6 else { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("spotify:") { return true }
        let hosts = ["spotify.com", "spotify.link", "youtube.com", "youtu.be", "music.apple.com",
                     "tidal.com", "deezer.com", "deezer.page.link", "soundcloud.com", "qobuz.com"]
        return hosts.contains { lower.contains($0) }
    }

    static func open(_ text: String) async throws -> FetchLinkResult {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return .content(try await FetchURLResolver.shared.resolve(link))
        } catch {
            // Mornye's extensions know many more services.
            guard MornyePresenter.isIncluded,
                  let result = try? await MornyeDownloader.shared.open(link: link) else { throw error }
            if case .none = result { throw error }
            return .mornye(MornyeLinkDestination(result: result))
        }
    }
}

/// A link's page, full screen.
struct FetchLinkCover: View {
    let result: FetchLinkResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch result {
                case .content(let content):
                    FetchURLPreviewView(content: content)
                case .mornye(let destination):
                    MornyeLinkView(destination: destination)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .tint(.primary)
                    .accessibilityLabel(Text("mornye_close"))
                }
            }
        }
    }
}
