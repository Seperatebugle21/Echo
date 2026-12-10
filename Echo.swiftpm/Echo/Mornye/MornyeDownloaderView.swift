import SwiftUI
import UIKit

// ============================================================
// MARK: - Mornye downloader
// ============================================================
//
// Fetch → Mornye: search and download with Mornye's sources without leaving
// Fetch. Options are Mornye's own sources and extensions; whatever is
// downloaded here lands in Fetch's downloads and in the library.

struct MornyeDownloaderView: View {

    @State private var downloader = MornyeDownloader.shared
    @State private var manager = FetchManager.shared
    @State private var loading = false
    @State private var error: String?
    @State private var link = ""
    @State private var openingLink = false
    @State private var linkResult: MornyeLinkDestination?
    @FocusState private var linkFocused: Bool

    var body: some View {

        let overview = downloader.overview

        List {

            Section {
                MornyeStatusHeader(overview: overview, loading: loading && overview == nil, error: error) {
                    Task { await load(refresh: true) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section {
                NavigationLink {
                    MornyeSearchView()
                } label: {
                    MornyeMenuRow(
                        title: "mornye_search",
                        detail: overview.flatMap { $0.name(of: $0.searchProvider) }
                            .map { String(format: EchoLocalization.string("mornye_search_via"), $0) }
                            ?? EchoLocalization.string("mornye_search_detail"),
                        systemImage: "magnifyingglass",
                        tint: .blue
                    )
                }
                .disabled(overview?.canSearch == false)

                NavigationLink {
                    MornyeOptionsView()
                } label: {
                    MornyeMenuRow(
                        title: "mornye_options",
                        detail: optionsDetail(overview),
                        systemImage: "slider.horizontal.3",
                        tint: .indigo,
                        badge: overview?.updatesAvailable ?? 0
                    )
                }
            }

            Section {
                HStack(spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(.secondary)
                    TextField("mornye_link_placeholder", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .focused($linkFocused)
                        .onSubmit { Task { await openLink() } }
                    if openingLink {
                        ProgressView()
                    } else if link.isEmpty {
                        Button("mornye_paste") {
                            link = UIPasteboard.general.string ?? ""
                            if !link.isEmpty { Task { await openLink() } }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                    } else {
                        Button("mornye_open_link") { Task { await openLink() } }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("mornye_link_title")
            } footer: {
                Text("mornye_link_footer")
            }

            Section {
                NavigationLink {
                    FetchQueueView()
                } label: {
                    MornyeMenuRow(
                        title: "fetchview_downloads",
                        detail: downloadsDetail,
                        systemImage: "arrow.down.circle.fill",
                        tint: .green
                    )
                }

                Button {
                    MornyePresenter.shared.open()
                } label: {
                    MornyeMenuRow(
                        title: "mornye_open_app",
                        detail: EchoLocalization.string("mornye_open_app_detail"),
                        systemImage: "arrow.up.forward.app.fill",
                        tint: .pink,
                        chevron: false
                    )
                }
                .buttonStyle(.plain)
            } footer: {
                Text("mornye_downloader_footer")
            }
        }
        .echoBackground()
        .navigationTitle("mornye_downloader_title")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $linkResult) { destination in
            MornyeLinkView(destination: destination)
        }
        .refreshable { await load(refresh: true) }
        .task { await load(refresh: false) }
    }

    private func optionsDetail(_ overview: MornyeOverview?) -> String {
        guard let overview else { return EchoLocalization.string("mornye_options_detail") }
        return String(format: EchoLocalization.string("mornye_options_summary"),
                      overview.repositories.count, overview.extensions.count)
    }

    private var downloadsDetail: String {
        let pending = manager.items.filter { $0.queueState == .pending }.count
        if pending > 0 { return String(format: EchoLocalization.string("fetchqueueview_summary_active"), pending) }
        return EchoLocalization.string("mornye_downloads_detail")
    }

    private func load(refresh: Bool) async {
        loading = true
        defer { loading = false }
        do {
            try await downloader.loadOverview(refresh: refresh)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openLink() async {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !openingLink else { return }
        linkFocused = false
        openingLink = true
        defer { openingLink = false }
        do {
            let result = try await downloader.open(link: text)
            if case .none = result {
                error = EchoLocalization.string("mornye_link_unknown")
            } else {
                error = nil
                linkResult = MornyeLinkDestination(result: result)
                link = ""
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}


// ============================================================
// MARK: - Header
// ============================================================

private struct MornyeStatusHeader: View {

    let overview: MornyeOverview?
    let loading: Bool
    let error: String?
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "waveform")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: "Mornye")
                        .font(.title2.bold())
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                if loading { ProgressView() }
            }

            if let overview, overview.isReady {
                HStack(spacing: 8) {
                    MornyeChip(
                        systemImage: "magnifyingglass",
                        text: overview.name(of: overview.searchProvider) ?? EchoLocalization.string("mornye_none")
                    )
                    MornyeChip(
                        systemImage: "arrow.down",
                        text: overview.name(of: overview.downloadService) ?? EchoLocalization.string("mornye_none")
                    )
                }
            }

            if let error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("catalog_retry", action: retry)
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                .padding(12)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let overview, overview.isReady, overview.extensions.isEmpty {
                Label("mornye_no_extensions", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        }
        .animation(.snappy, value: error)
    }

    private var statusText: String {
        guard let overview else { return EchoLocalization.string("mornye_starting") }
        if !overview.isReady { return EchoLocalization.string("mornye_starting") }
        return String(format: EchoLocalization.string("mornye_status_summary"), overview.enabledCount, overview.repositories.count)
    }
}

struct MornyeChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

struct MornyeMenuRow: View {
    let title: LocalizedStringKey
    let detail: String
    let systemImage: String
    let tint: Color
    var badge = 0
    var chevron = true

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if badge > 0 {
                Text("\(badge)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red, in: Capsule())
            }
            if !chevron {
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}


// ============================================================
// MARK: - Search
// ============================================================

struct MornyeSearchView: View {

    @State private var downloader = MornyeDownloader.shared
    @State private var query = ""
    @State private var submitted = ""
    @State private var provider: String?
    @State private var filter: String?
    @State private var results: [MornyeItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>?
    @AppStorage("mornye.recentSearches") private var recentStorage = ""

    private var providers: [MornyeSearchProvider] { downloader.overview?.searchProviders ?? [] }
    private var currentProvider: MornyeSearchProvider? {
        let id = provider ?? downloader.overview?.searchProvider
        return providers.first { $0.id == id } ?? providers.first
    }
    private var recent: [String] { recentStorage.split(separator: "\n").map(String.init) }

    var body: some View {
        List {
            if let filters = currentProvider?.filters, !filters.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(nil, label: EchoLocalization.string("mornye_filter_all"))
                            ForEach(filters) { item in filterChip(item.id, label: item.label) }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.secondary)
                    Button("catalog_retry") { search() }
                }
            }

            if submitted.isEmpty {
                if !recent.isEmpty {
                    Section {
                        ForEach(recent, id: \.self) { term in
                            Button {
                                query = term
                                submit()
                            } label: {
                                Label(term, systemImage: "clock.arrow.circlepath")
                                    .foregroundStyle(.primary)
                            }
                        }
                    } header: {
                        HStack {
                            Text("mornye_recent_searches")
                            Spacer()
                            Button("mornye_clear") { withAnimation { recentStorage = "" } }
                                .font(.caption.weight(.semibold))
                                .textCase(nil)
                                .buttonStyle(.borderless)
                        }
                    }
                } else if !loading {
                    ContentUnavailableView(
                        "catalog_search_discover",
                        systemImage: "magnifyingglass",
                        description: Text(currentProvider.map { String(format: EchoLocalization.string("mornye_search_via"), $0.name) } ?? "")
                    )
                }
            } else {
                MornyeResultSections(results: results)

                if results.isEmpty, !loading, error == nil {
                    ContentUnavailableView.search(text: submitted)
                }
            }
        }
        .overlay {
            if loading && results.isEmpty {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .animation(.snappy(duration: 0.25), value: results.map(\.key))
        .mornyeDownloadPrompt()
        .echoBackground()
        .navigationTitle("mornye_search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(currentProvider?.placeholder ?? EchoLocalization.string("catalog_search_songs_albums"))
        )
        .onSubmit(of: .search) { submit() }
        .onChange(of: query) { _, value in
            if value.isEmpty {
                searchTask?.cancel()
                submitted = ""
                results = []
                error = nil
                loading = false
            }
        }
        .toolbar {
            if providers.count > 1 {
                Menu {
                    Picker("mornye_search_provider", selection: Binding(
                        get: { currentProvider?.id ?? "" },
                        set: { id in
                            provider = id
                            filter = nil
                            Task { try? await downloader.setSearchProvider(id) }
                            search()
                        }
                    )) {
                        ForEach(providers) { item in
                            Label { Text(item.name) } icon: { MornyeIcon(path: item.iconPath, size: 20) }
                                .tag(item.id)
                        }
                    }
                } label: {
                    MornyeIcon(path: currentProvider?.iconPath, symbol: "line.3.horizontal.decrease", size: 28)
                }
            }
        }
        .task {
            if downloader.overview == nil { try? await downloader.loadOverview() }
        }
        .onDisappear { searchTask?.cancel() }
    }

    private func filterChip(_ id: String?, label: String) -> some View {
        let selected = filter == id
        return Button {
            withAnimation(.snappy) { filter = id }
            search()
        } label: {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        submitted = term
        recentStorage = ([term] + recent.filter { $0.caseInsensitiveCompare(term) != .orderedSame })
            .prefix(8).joined(separator: "\n")
        search()
    }

    private func search() {
        guard !submitted.isEmpty else { return }
        searchTask?.cancel()
        let term = submitted
        let providerID = currentProvider?.id
        let filterID = filter
        loading = true
        error = nil
        searchTask = Task {
            do {
                let found = try await downloader.search(term, provider: providerID, filter: filterID)
                guard !Task.isCancelled else { return }
                results = found
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

/// Songs first, then albums, playlists and artists.
struct MornyeResultSections: View {

    let results: [MornyeItem]

    var body: some View {
        let tracks = results.filter { $0.kind == .track }
        if !tracks.isEmpty {
            Section("catalog_songs") {
                ForEach(tracks) { MornyeTrackRow(track: $0) }
            }
        }
        ForEach([MornyeItem.Kind.album, .playlist, .artist], id: \.self) { kind in
            let items = results.filter { $0.kind == kind }
            if !items.isEmpty {
                Section(LocalizedStringKey("extensions_results_\(kind.rawValue)")) {
                    ForEach(items) { item in
                        NavigationLink {
                            MornyeCollectionView(item: item)
                        } label: {
                            MornyeCollectionRow(item: item)
                        }
                    }
                }
            }
        }
    }
}


// ============================================================
// MARK: - Rows
// ============================================================

struct MornyeTrackRow: View {

    let track: MornyeItem
    var number: Int? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let number {
                Text("\(number)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 24)
            } else {
                FetchCoverView(url: track.coverURL, size: 48)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(track.title)
                        .font(.headline)
                        .lineLimit(1)
                    if track.isExplicit {
                        Image(systemName: "e.square.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if let quality = track.quality, !quality.isEmpty {
                Text(quality)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .lineLimit(1)
            }

            MornyeDownloadButton(track: track)
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        [track.artist, track.duration].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct MornyeCollectionRow: View {
    let item: MornyeItem

    var body: some View {
        HStack(spacing: 12) {
            if item.kind == .artist {
                FetchCoverView(url: item.coverURL, symbol: "music.mic", size: 52, cornerRadius: 26)
            } else {
                FetchCoverView(url: item.coverURL, symbol: item.kind == .album ? "square.stack.fill" : "music.note.list", size: 52)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !item.artist.isEmpty, item.kind != .artist { parts.append(item.artist) }
        if let year = item.year { parts.append(year) }
        if let total = item.totalTracks, total > 0 {
            parts.append(String(format: EchoLocalization.string("mornye_track_count"), total))
        }
        return parts.joined(separator: " · ")
    }
}

/// Download, its progress, or a check once Echo has the song.
struct MornyeDownloadButton: View {

    let track: MornyeItem
    @State private var manager = FetchManager.shared
    @Environment(\.mornyeAskDownload) private var ask

    var body: some View {
        let state = MornyeFetchQueue.state(of: track)
        if state == .inLibrary || state == .done,
           let song = MusicLibraryManager.shared.songMatching(title: track.title, artist: track.artist) {
            FetchInLibraryCheck(song: song) { redownload(replacing: song) }
        } else {
            downloadButton(state)
        }
    }

    /// Downloads the song again over the one in the library.
    private func redownload(replacing song: Song) {
        let track = track
        let request = MornyeDownloadRequest(
            target: .fetch(count: 1) {
                await FetchReplacement.$songID.withValue(song.id) {
                    _ = await MornyeFetchQueue.download(track, choice: FetchDownloadChoice.current ?? .defaults)
                }
            },
            title: track.title,
            subtitle: track.artist.isEmpty ? nil : track.artist,
            coverURL: track.coverURL
        )
        MornyeDownloadStart.start(request, ask: ask)
    }

    private func downloadButton(_ state: MornyeTrackState) -> some View {
        Button {
            // A failed song is tried again as it was asked for.
            if let item = MornyeFetchQueue.queueItem(for: track), item.queueState == .failed {
                FetchManager.shared.retry(item)
            } else {
                MornyeDownloadStart.start(.track(track), ask: ask)
            }
        } label: {
            ZStack {
                switch state {
                case .available:
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(Color.accentColor)
                case .failed:
                    Image(systemName: "arrow.clockwise.circle")
                        .foregroundStyle(.orange)
                case .queued:
                    Image(systemName: "clock")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 17, weight: .semibold))
                case .downloading(let progress):
                    Circle()
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: max(0.04, progress))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: progress)
                    Image(systemName: "stop.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(Color.accentColor)
                case .done, .inLibrary:
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            .font(.system(size: 24, weight: .regular))
            .frame(width: 30, height: 30)
            .contentTransition(.symbolEffect(.replace))
            .animation(.snappy, value: stateKey(state))
        }
        .buttonStyle(.borderless)
        .disabled(!(state == .available || state == .failed) || track.track == nil)
        .opacity(track.track == nil ? 0.3 : 1)
        .accessibilityLabel(Text(accessibilityKey(state)))
    }

    private func stateKey(_ state: MornyeTrackState) -> Int {
        switch state {
        case .available: return 0
        case .failed: return 1
        case .queued: return 2
        case .downloading: return 3
        case .done, .inLibrary: return 4
        }
    }

    private func accessibilityKey(_ state: MornyeTrackState) -> LocalizedStringKey {
        switch state {
        case .available: return "mornye_download"
        case .failed: return "fetchqueueview_retry"
        case .queued: return "fetchqueueview_queued"
        case .downloading: return "fetchqueueview_downloading"
        case .done, .inLibrary: return "catalog_downloaded"
        }
    }
}


// ============================================================
// MARK: - Album, playlist or artist
// ============================================================

struct MornyeCollectionView: View {

    let item: MornyeItem
    /// Set when opened to complete an album in the library: its songs join that album.
    var destinationAlbum: LibraryAlbumDestination? = nil

    @State private var collection: MornyeCollection?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            if let collection {
                MornyeTrackList(
                    kind: item.kind,
                    key: item.key,
                    title: collection.title.isEmpty ? item.title : collection.title,
                    subtitle: collection.subtitle ?? (item.artist.isEmpty ? nil : item.artist),
                    coverURL: collection.coverURL ?? item.coverURL,
                    tracks: collection.tracks,
                    destinationAlbum: destinationAlbum
                )

                if !collection.albums.isEmpty {
                    Section("extensions_results_album") {
                        ForEach(collection.albums) { album in
                            NavigationLink {
                                MornyeCollectionView(item: album)
                            } label: {
                                MornyeCollectionRow(item: album)
                            }
                        }
                    }
                }
            } else if let error {
                ContentUnavailableView {
                    Label("mornye_downloader_failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("catalog_retry") { Task { await load() } }
                }
            }
        }
        .overlay {
            if loading && collection == nil { ProgressView().controlSize(.large) }
        }
        .mornyeDownloadPrompt()
        .echoBackground()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if collection == nil { await load() } }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let loaded = try await MornyeDownloader.shared.collection(item)
            withAnimation(.snappy) { collection = loaded; error = nil }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A pasted link, opened.
struct MornyeLinkDestination: Identifiable, Hashable {
    let id = UUID()
    let result: MornyeLinkResult

    static func == (lhs: MornyeLinkDestination, rhs: MornyeLinkDestination) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct MornyeLinkView: View {

    let destination: MornyeLinkDestination

    var body: some View {
        content.mornyeDownloadPrompt()
    }

    @ViewBuilder
    private var content: some View {
        switch destination.result {
        case .artist(let artist):
            MornyeCollectionView(item: artist)
        case .collection(let kind, let title, let coverURL, let tracks):
            List {
                MornyeTrackList(
                    kind: kind,
                    key: "link|\(destination.id)",
                    title: title,
                    subtitle: tracks.first.map(\.artist),
                    coverURL: coverURL ?? tracks.first?.coverURL,
                    tracks: tracks
                )
            }
            .echoBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        case .tracks(let tracks):
            List {
                Section("catalog_songs") {
                    ForEach(tracks) { MornyeTrackRow(track: $0) }
                }
            }
            .echoBackground()
            .navigationTitle("catalog_songs")
            .navigationBarTitleDisplayMode(.inline)
        case .none:
            ContentUnavailableView("mornye_link_unknown", systemImage: "link")
        }
    }
}

/// The header of an album or playlist with "Download all", then its songs.
struct MornyeTrackList: View {

    let kind: MornyeItem.Kind
    let key: String
    let title: String
    let subtitle: String?
    let coverURL: URL?
    let tracks: [MornyeItem]
    /// An album in the library these songs join, from "Find missing songs".
    var destinationAlbum: LibraryAlbumDestination? = nil

    @State private var manager = FetchManager.shared
    @State private var library = MusicLibraryManager.shared
    @Environment(\.mornyeAskDownload) private var ask
    @State private var message: String?
    @State private var addedToAlbum = 0

    var body: some View {
        let missing = tracks.filter(MornyeFetchQueue.needsDownload).count

        Section {
            FetchCollectionHeader(
                title: title,
                subtitle: subtitle,
                detail: tracks.isEmpty ? nil
                    : String(format: EchoLocalization.string("mornye_track_count"), tracks.count) + totalDuration,
                artworkURL: coverURL,
                symbol: kind == .artist ? "music.mic" : kind == .album ? "square.stack.fill" : "music.note.list",
                round: kind == .artist,
                actions: tracks.isEmpty ? [] : actions(missing: missing),
                message: message
            )
            .fetchHeaderRow()

            if let destinationAlbum, !tracks.isEmpty {
                albumCompletion(destinationAlbum)
            }
        }

        if !tracks.isEmpty {
            Section("catalog_songs") {
                ForEach(Array(tracks.enumerated()), id: \.element.key) { index, track in
                    MornyeTrackRow(track: track, number: kind == .album ? index + 1 : nil)
                }
            }
        }
    }

    /// The album the songs join, and adding the ones Echo already has.
    @ViewBuilder
    private func albumCompletion(_ album: LibraryAlbumDestination) -> some View {
        let _ = library.songRevision
        let existing = MornyeFetchQueue.existingCount(tracks, toAddTo: album)
        Text("album_completion_target \(album.name)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        Text("album_completion_add_hint")
            .font(.caption)
            .foregroundStyle(.secondary)
        Button("album_add_existing \(existing)", systemImage: "plus.circle") {
            let count = MornyeFetchQueue.addExisting(tracks, to: album)
            withAnimation(.snappy) {
                message = String(format: String(localized: "album_add_existing_result"), count)
            }
        }
        .disabled(existing == 0)
    }

    private func actions(missing: Int) -> [FetchCollectionAction] {
        if let destinationAlbum {
            let _ = library.songRevision
            var primary = FetchCollectionAction(
                id: "download",
                title: EchoLocalization.string("album_download_and_add"),
                detail: EchoLocalization.string("album_completion_add_hint"),
                systemImage: "arrow.down",
                prominent: true,
                busy: false
            ) { downloadAll(asPlaylist: false) }
            primary.disabled = !MornyeFetchQueue.needsAlbumAssignment(tracks, to: destinationAlbum)
            return [primary]
        }
        var actions = [FetchCollectionAction.download(count: missing, isAlbum: kind == .album) {
            downloadAll(asPlaylist: false)
        }]
        if kind == .playlist {
            actions.append(.transfer { downloadAll(asPlaylist: true) })
        }
        return actions
    }

    private var totalDuration: String {
        let seconds = tracks.reduce(0) { $0 + $1.durationMs } / 1000
        guard seconds > 0 else { return "" }
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 3600 ? [.hours, .minutes] : [.minutes]
        let formatted = Duration.seconds(seconds).formatted(
            .units(allowed: units, width: .abbreviated).locale(EchoLanguage.current.locale)
        )
        return " · " + formatted
    }

    private func downloadAll(asPlaylist: Bool) {
        let request = MornyeDownloadRequest(
            target: .collection(
                tracks: tracks,
                kind: kind == .album ? .album : .playlist,
                key: key,
                asPlaylist: asPlaylist
            ),
            title: title,
            subtitle: subtitle,
            coverURL: coverURL,
            onQueued: { queued in
                withAnimation(.snappy) {
                    if destinationAlbum != nil {
                        message = String(format: String(localized: "album_completion_result"), queued, addedToAlbum, 0)
                    } else {
                        message = String(
                            format: EchoLocalization.string(asPlaylist ? "mornye_playlist_queued" : "mornye_queued"),
                            queued
                        )
                    }
                }
            },
            destinationAlbum: asPlaylist ? nil : destinationAlbum,
            onAddedToAlbum: { addedToAlbum = $0 }
        )
        MornyeDownloadStart.start(request, ask: ask)
    }
}
