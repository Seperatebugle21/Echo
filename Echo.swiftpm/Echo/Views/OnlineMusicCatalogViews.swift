import SwiftUI

struct FetchURLPreviewView: View {
    let content: FetchURLResolvedContent
    var body: some View {
        Group {
        switch content {
        case .artist(let artist): OnlineArtistCatalogView(artist: artist)
        case .album(let album): OnlineAlbumDetailView(album: album)
        case .youtubeTrack(let track):
            OnlineSongDetailView(track: track.catalogTrack)
        case .youtubePlaylist(let playlist):
            OnlineTrackCollectionView(title: playlist.title, artworkURL: playlist.artworkURL,
                tracks: playlist.tracks.map(\.catalogTrack), skippedCount: playlist.skippedCount, importable: true)
        default: LegacyFetchURLPreviewView(content: content)
        }
        }
    }
}

struct CatalogArtwork: View {
    let url: URL?
    var size: CGFloat = 128
    var body: some View {
        AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: {
            RoundedRectangle(cornerRadius: 14).fill(.secondary.opacity(0.15))
                .overlay { Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityHidden(true)
    }
}

struct CatalogTrackRow: View {
    let track: OnlineMusicTrack
    let action: () -> Void
    var play: (() -> Void)? = nil
    private let downloads = CatalogDownloads.shared
    var body: some View {
        let status = downloads.statusKey(track)
        Button(action: status == "catalog_downloaded" ? play ?? action : action) {
            HStack(spacing: 12) {
                CatalogArtwork(url: track.artworkURL, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                    Text(track.artistName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if let album = track.album, !album.isEmpty { Text(album).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if let status { Text(LocalizedStringKey(status)).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Image(systemName: status == "catalog_downloaded" ? "checkmark.circle" : status == "catalog_queued" ? "clock" : "arrow.down.circle")
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled((status == "catalog_downloaded" && play == nil) || status == "catalog_queued" || (downloads.busy && status != "catalog_downloaded"))
        .accessibilityLabel(status == "catalog_downloaded" && play != nil
            ? Text("catalog_play_track \(track.title)") : Text("catalog_download_track \(track.title)"))
    }
}

struct OnlineArtistCatalogView: View {
    @State private var model: OnlineArtistCatalogModel
    @State private var query = ""
    @State private var albumsSelected = false
    @State private var showConfirmation = false
    @State private var result: String?
    @State private var downloading = false
    @State private var choices: MornyeDownloadRequest?
    private let downloads = CatalogDownloads.shared
    init(artist: OnlineArtistReference) { _model = State(initialValue: OnlineArtistCatalogModel(artist: artist)) }
    private var filteredTracks: [OnlineMusicTrack] { model.tracks.filter { OnlineCatalogLogic.matches($0, query: query) } }
    private var filteredAlbums: [OnlineMusicAlbum] {
        model.albums.filter { query.isEmpty || $0.title.localizedStandardContains(query) || $0.artistName.localizedStandardContains(query) }
    }
    var body: some View {
        List {
            Section {
                FetchCollectionHeader(
                    title: model.artist.name.isEmpty ? model.artist.provider.name : model.artist.name,
                    subtitle: model.artist.provider.name,
                    detail: String(format: EchoLocalization.string("fetch_collection_songs_count"), model.tracks.count),
                    artworkURL: model.artist.artworkURL,
                    symbol: "music.mic",
                    round: true,
                    actions: [artistAction]
                )
                .fetchHeaderRow()
                if model.loading {
                    ProgressView()
                    Text("catalog_loading_albums \(model.loadedAlbums) \(model.albums.count)").font(.caption).foregroundStyle(.secondary)
                }
                if let error = model.error {
                    Text(error).foregroundStyle(.secondary)
                    if model.artist.provider == .spotify, !SpotifyManager.shared.isConnected {
                        Button("catalog_connect_spotify") { SpotifyManager.shared.connect() }
                    } else { Button("catalog_retry") { Task { await model.retry() } } }
                }
                if model.skippedCount > 0 { Text("catalog_skipped_tracks \(model.skippedCount)").font(.caption).foregroundStyle(.secondary) }
                Picker("catalog_content", selection: $albumsSelected) {
                    Text("catalog_songs").tag(false)
                    Text("catalog_albums").tag(true)
                }.pickerStyle(.segmented)
            }
            if albumsSelected {
                ForEach(filteredAlbums) { album in
                    NavigationLink { OnlineAlbumDetailView(album: album) } label: {
                        CatalogAlbumRow(album: album)
                    }
                    .albumFavoriteActions(FavoriteAlbum(album: album), swipe: true)
                }
            } else {
                ForEach(filteredTracks) { track in
                    CatalogTrackRow(track: track) { requestDownload([track]) }
                }
            }
                if !model.loading && model.error == nil && (albumsSelected ? filteredAlbums.isEmpty : filteredTracks.isEmpty) {
                Text(LocalizedStringKey(query.isEmpty ? "catalog_empty" : "catalog_no_search_results")).foregroundStyle(.secondary)
            }
        }
        .echoBackground()
        .navigationTitle("catalog_artist")
        .searchable(text: $query, prompt: "catalog_search")
        .task(id: SpotifyManager.shared.isConnected) { await model.load() }
        .confirmationDialog("catalog_confirm_download", isPresented: $showConfirmation, titleVisibility: .visible) {
            Button("catalog_download_new \(downloads.pending(model.tracks).count)") { requestDownload(model.tracks) }
        } message: { Text("catalog_bulk_detail") }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .alert("catalog_download_result_title", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("catalog_done", role: .cancel) { result = nil }
        } message: { Text(result ?? "") }
    }
    private var artistAction: FetchCollectionAction {
        var action = FetchCollectionAction.download(
            count: model.complete ? downloads.pending(model.tracks).count : max(model.tracks.count, 1),
            busy: downloading || (model.loading && !model.complete)
        ) {
            showConfirmation = true
        }
        action.disabled = action.disabled || !model.complete || downloads.busy
        return action
    }

    private func requestDownload(_ tracks: [OnlineMusicTrack]) {
        let single = tracks.count == 1 ? tracks.first : nil
        FetchDownloadChoice.gate(
            title: single?.title ?? model.artist.name,
            subtitle: single?.artistName,
            coverURL: single?.artworkURL ?? model.artist.artworkURL,
            count: downloads.pending(tracks).count,
            ask: { choices = $0 }
        ) {
            await download(tracks)
        }
    }

    private func download(_ tracks: [OnlineMusicTrack]) async {
        guard !downloading else { return }
        downloading = true
        result = await downloads.enqueue(tracks).message
        downloading = false
    }
}

struct CatalogAlbumRow: View {
    let album: OnlineMusicAlbum
    var body: some View {
        HStack(spacing: 12) {
            CatalogArtwork(url: album.artworkURL, size: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.headline)
                Text(album.artistName).font(.subheadline).foregroundStyle(.secondary)
                if let year = album.year { Text(year).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct OnlineAlbumDetailView: View {
    let album: OnlineMusicAlbum
    var showsFavoriteAction = true
    var destinationAlbum: LibraryAlbumDestination? = nil
    @State private var collection: OnlineTrackCollection?
    @State private var error: String?
    @State private var retry = 0
    var body: some View {
        Group {
            if let collection {
                OnlineTrackCollectionView(title: album.title, artworkURL: collection.artworkURL,
                    tracks: collection.tracks, skippedCount: collection.skippedCount, importable: false, isAlbum: true,
                    destinationAlbum: destinationAlbum ?? LibraryAlbumDestination(name: album.title, artist: album.artistName),
                    subtitle: album.artistName)
            } else if let error {
                VStack(spacing: 16) {
                    Text(error)
                    if album.provider == .spotify, !SpotifyManager.shared.isConnected {
                        Button("catalog_connect_spotify") { SpotifyManager.shared.connect() }
                    } else { Button("catalog_retry") { retry += 1 } }
                }.padding()
            } else { ProgressView("catalog_loading") }
        }
        .echoBackground()
        .navigationTitle(album.title)
        .toolbar {
            if showsFavoriteAction {
                ToolbarItem(placement: .topBarTrailing) {
                    Group {
                    AlbumFavoriteButton(album: FavoriteAlbum(album: album)).labelStyle(.iconOnly)
                    }.tint(.primary)
                }
            }
        }
        .task(id: "\(retry):\(SpotifyManager.shared.isConnected)") {
            guard collection == nil else { return }
            error = nil
            do { collection = try await OnlineMusicCatalogStore.shared.tracks(for: album) }
            catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct OnlineTrackCollectionView: View {
    @Environment(MusicLibraryManager.self) private var library
    @Environment(AudioPlayerManager.self) private var player
    @State private var selectedSong: Song?
    let title: String
    let artworkURL: URL?
    let tracks: [OnlineMusicTrack]
    let skippedCount: Int
    let importable: Bool
    var isAlbum = false
    var destinationAlbum: LibraryAlbumDestination? = nil
    /// The artist or owner, under the title.
    var subtitle: String? = nil
    @State private var query = ""
    @State private var confirmDownload = false
    @State private var confirmImport = false
    @State private var busy = false
    @State private var result: String?
    @State private var choices: MornyeDownloadRequest?
    private let downloads = CatalogDownloads.shared
    private var filtered: [OnlineMusicTrack] { tracks.filter { OnlineCatalogLogic.matches($0, query: query) } }
    var body: some View {
        List {
            Section {
                FetchCollectionHeader(
                    title: title,
                    subtitle: subtitle,
                    detail: String(format: EchoLocalization.string("fetch_collection_songs_count"), tracks.count),
                    artworkURL: artworkURL,
                    symbol: isAlbum ? "square.stack.fill" : "music.note.list",
                    actions: headerActions
                )
                .fetchHeaderRow()
                if isAlbum { AlbumPlaybackControls(songs: localSongs) }
                if skippedCount > 0 { Text("catalog_skipped_tracks \(skippedCount)").font(.caption).foregroundStyle(.secondary) }
                if let destinationAlbum {
                    Text("album_completion_target \(destinationAlbum.name)").font(.subheadline).foregroundStyle(.secondary)
                    Text("album_completion_add_hint").font(.caption).foregroundStyle(.secondary)
                    Button("album_add_existing \(downloads.existingCount(tracks, toAddTo: destinationAlbum))", systemImage: "plus.circle") {
                        let count = downloads.addExisting(tracks, to: destinationAlbum)
                        result = String(format: String(localized: "album_add_existing_result"), count)
                    }.disabled(downloads.existingCount(tracks, toAddTo: destinationAlbum) == 0 || busy || downloads.busy)
                }
            }
            ForEach(OnlineCatalogLogic.uniqueTracks(filtered)) { track in
                CatalogTrackRow(track: track, action: { requestDownload([track]) },
                    play: isAlbum ? { play(track) } : nil)
                    .contextMenu {
                        if let song = downloads.localSong(track), isAlbum {
                            Button("album_song_options", systemImage: "ellipsis") { selectedSong = song }
                        }
                    }
            }
            if filtered.isEmpty { Text(LocalizedStringKey(query.isEmpty ? "catalog_empty" : "catalog_no_search_results")).foregroundStyle(.secondary) }
        }
        .echoBackground()
        .navigationTitle(LocalizedStringKey(isAlbum ? "catalog_album" : importable ? "catalog_playlist" : "catalog_songs"))
        .searchable(text: $query, prompt: Text(LocalizedStringKey(isAlbum ? "album_search" : "catalog_search")))
        .sheet(item: $selectedSong) { SongOptionsView(song: $0) }
        .confirmationDialog("catalog_confirm_download", isPresented: $confirmDownload, titleVisibility: .visible) {
            if destinationAlbum != nil {
                Button("album_download_and_add") { requestDownload(tracks) }
            } else {
                Button("catalog_download_new \(downloads.pending(tracks).count)") { requestDownload(tracks) }
            }
        } message: { Text(LocalizedStringKey(destinationAlbum == nil ? "catalog_bulk_detail" : "album_completion_add_hint")) }
        .confirmationDialog("fetchurlviews_transfer_confirmation", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("fetchurlviews_transfer_to_echo") { requestTransfer() }
        } message: { Text("fetchurlviews_transfer_message") }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .alert("catalog_download_result_title", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("catalog_done", role: .cancel) { result = nil }
        } message: { Text(result ?? "") }
    }
    private var localSongs: [Song] {
        var seen: Set<UUID> = []
        return OnlineCatalogLogic.uniqueTracks(filtered).compactMap { downloads.localSong($0) }
            .filter { seen.insert($0.id).inserted }
    }
    private var headerActions: [FetchCollectionAction] {
        let pending = downloads.pending(tracks).count
        let startDownload: () -> Void = {
            if tracks.count == 1 { requestDownload(tracks) } else { confirmDownload = true }
        }
        var primary: FetchCollectionAction
        if destinationAlbum != nil, canDownload {
            primary = FetchCollectionAction(id: "download", title: EchoLocalization.string("album_download_and_add"),
                detail: EchoLocalization.string("album_completion_add_hint"), systemImage: "arrow.down",
                prominent: true, busy: busy, perform: startDownload)
        } else {
            primary = .download(count: canDownload ? pending : 0, isAlbum: isAlbum, busy: busy, perform: startDownload)
        }
        primary.disabled = primary.disabled || downloads.busy
        var actions = [primary]
        if importable {
            actions.append(.transfer(disabled: tracks.isEmpty || busy || downloads.busy) { confirmImport = true })
        }
        return actions
    }

    private var canDownload: Bool {
        !downloads.pending(tracks).isEmpty || destinationAlbum.map { downloads.needsAlbumAssignment(tracks, to: $0) } == true
    }
    private func play(_ track: OnlineMusicTrack) {
        guard let song = downloads.localSong(track), let url = library.getURL(for: song) else { return }
        player.lastPlaybackDirection = .fade
        player.play(song: song, url: url, queue: localSongs)
        player.allSongs = library.songs
        player.fillAutoNext(from: library.songs)
    }
    private func requestDownload(_ tracks: [OnlineMusicTrack]) {
        let single = tracks.count == 1 ? tracks.first : nil
        FetchDownloadChoice.gate(
            title: single?.title ?? title,
            subtitle: single?.artistName ?? subtitle,
            coverURL: single?.artworkURL ?? artworkURL,
            count: max(downloads.pending(tracks).count, 1),
            ask: { choices = $0 }
        ) {
            await download(tracks)
        }
    }

    private func requestTransfer() {
        FetchDownloadChoice.gate(
            title: title, subtitle: subtitle, coverURL: artworkURL,
            count: max(downloads.pending(tracks).count, 1),
            ask: { choices = $0 }
        ) {
            await transfer()
        }
    }

    private func download(_ tracks: [OnlineMusicTrack]) async {
        guard !busy else { return }
        busy = true
        let outcome = await downloads.enqueue(tracks, destinationAlbum: destinationAlbum)
        result = destinationAlbum == nil ? outcome.message : outcome.albumMessage
        busy = false
    }
    private func transfer() async {
        guard !busy else { return }
        busy = true
        result = await downloads.importPlaylist(title: title, artworkURL: artworkURL, tracks: tracks).message
        busy = false
    }
}
