import SwiftUI

// ============================================================
// MARK: - Search results
// ============================================================
//
// One layout for what Spotify, YouTube Music and Mornye's sources find:
// the best match large on top, then songs with a preview and a download
// button, then albums, playlists and artists as rows of covers.

/// A search result from any source.
struct FetchResult: Identifiable {

    enum Kind: Int { case track, album, playlist, artist }

    enum Payload {
        case catalogTrack(OnlineMusicTrack)
        case catalogAlbum(OnlineMusicAlbum)
        case catalogArtist(OnlineArtistReference)
        case mornye(MornyeItem)
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let coverURL: URL?
    let payload: Payload
    /// The place the source gave it, its own idea of relevance.
    let order: Int

    init(track: OnlineMusicTrack, order: Int) {
        id = "track|\(track.id)"
        kind = .track
        title = track.title
        subtitle = track.artistName
        coverURL = track.artworkURL
        payload = .catalogTrack(track)
        self.order = order
    }

    init(album: OnlineMusicAlbum, order: Int) {
        id = "album|\(album.id)"
        kind = .album
        title = album.title
        subtitle = [album.artistName, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        coverURL = album.artworkURL
        payload = .catalogAlbum(album)
        self.order = order
    }

    init(artist: OnlineArtistReference, order: Int) {
        id = "artist|\(artist.id)"
        kind = .artist
        title = artist.name
        subtitle = ""
        coverURL = artist.artworkURL
        payload = .catalogArtist(artist)
        self.order = order
    }

    init(mornye item: MornyeItem, order: Int) {
        id = "mornye|\(item.key)"
        switch item.kind {
        case .track: kind = .track
        case .album: kind = .album
        case .playlist: kind = .playlist
        case .artist: kind = .artist
        }
        title = item.title
        var parts: [String] = []
        if !item.artist.isEmpty, item.kind != .artist { parts.append(item.artist) }
        if item.kind != .track, let year = item.year { parts.append(year) }
        subtitle = parts.joined(separator: " · ")
        coverURL = item.coverURL
        payload = .mornye(item)
        self.order = order
    }

    var kindLabel: LocalizedStringKey {
        switch kind {
        case .track: "fetch_kind_song"
        case .album: "fetch_kind_album"
        case .playlist: "fetch_kind_playlist"
        case .artist: "fetch_kind_artist"
        }
    }

    var symbol: String {
        switch kind {
        case .track: "music.note"
        case .album: "square.stack.fill"
        case .playlist: "music.note.list"
        case .artist: "music.mic"
        }
    }

    /// The artist of a song, for previews.
    var artist: String {
        switch payload {
        case .catalogTrack(let track): track.artistName
        case .mornye(let item): item.artist
        default: subtitle
        }
    }
}


// MARK: - Ranking

enum FetchRanking {

    static func plain(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let cleaned = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return cleaned.split(separator: " ").joined(separator: " ")
    }

    /// How well a result answers the query; higher is better.
    static func score(_ result: FetchResult, query: String) -> Int {
        let q = plain(query)
        guard !q.isEmpty else { return 0 }
        let title = plain(result.title)
        let artist = plain(result.artist)
        // The source's own order still counts a little.
        let base = max(0, 10 - result.order)
        var score = 0
        if title == q {
            score = result.kind == .artist ? 120 : 100
        } else if !artist.isEmpty, q == "\(artist) \(title)" || q == "\(title) \(artist)" {
            score = 110
        } else if title.hasPrefix(q) {
            score = 80
        } else {
            let words = q.split(separator: " ")
            let haystack = "\(title) \(artist)"
            if words.allSatisfy({ haystack.contains($0) }) {
                score = 60
            } else if title.contains(q) {
                score = 45
            }
        }
        return score + base
    }

    struct Arranged {
        var top: FetchResult?
        var tracks: [FetchResult] = []
        var albums: [FetchResult] = []
        var playlists: [FetchResult] = []
        var artists: [FetchResult] = []
    }

    static func arrange(_ results: [FetchResult], query: String) -> Arranged {
        var arranged = Arranged()
        let scored = results.map { ($0, score($0, query: query)) }
        func sorted(_ kind: FetchResult.Kind) -> [FetchResult] {
            scored.filter { $0.0.kind == kind }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.order < $1.0.order }
                .map(\.0)
        }
        let tracks = sorted(.track)
        let albums = sorted(.album)
        let playlists = sorted(.playlist)
        let artists = sorted(.artist)
        let candidates = Array(tracks.prefix(3)) + Array(albums.prefix(2)) + Array(artists.prefix(2)) + Array(playlists.prefix(1))
        let top = candidates.max { score($0, query: query) < score($1, query: query) } ?? results.first
        arranged.top = top
        arranged.tracks = tracks.filter { $0.id != top?.id }
        arranged.albums = albums.filter { $0.id != top?.id }
        arranged.playlists = playlists.filter { $0.id != top?.id }
        arranged.artists = artists.filter { $0.id != top?.id }
        return arranged
    }
}


// MARK: - Layout

/// The results as list sections.
struct FetchResultsLayout: View {
    let results: [FetchResult]
    let query: String

    @State private var showAllSongs = false

    var body: some View {
        let arranged = FetchRanking.arrange(results, query: query)
        let songs = showAllSongs ? arranged.tracks : Array(arranged.tracks.prefix(5))

        if let top = arranged.top {
            Section {
                FetchTopResultCard(result: top)
                    .fetchResultRow()
            } header: {
                Text("fetch_top_result")
            }
        }

        if !songs.isEmpty {
            Section {
                ForEach(songs) { FetchResultTrackRow(result: $0) }
                if arranged.tracks.count > 5 {
                    Button {
                        withAnimation(.snappy) { showAllSongs.toggle() }
                    } label: {
                        Text(LocalizedStringKey(showAllSongs ? "fetch_show_less" : "fetch_show_more"))
                            .font(.subheadline.weight(.semibold))
                    }
                }
            } header: {
                Text("catalog_songs")
            }
        }

        shelf("catalog_albums", arranged.albums)
        shelf("extensions_results_playlist", arranged.playlists)
        shelf("catalog_artists", arranged.artists)
    }

    @ViewBuilder
    private func shelf(_ title: LocalizedStringKey, _ items: [FetchResult]) -> some View {
        if !items.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { FetchResultCard(result: $0) }
                    }
                    .padding(.horizontal, 16)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .fetchResultRow(vertical: 4)
            } header: {
                Text(title)
            }
        }
    }
}

extension View {
    /// A list row without its background, edge to edge.
    func fetchResultRow(vertical: CGFloat = 6) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: vertical, leading: 0, bottom: vertical, trailing: 0))
    }
}


// MARK: - Where a result leads

struct FetchResultDestination: View {
    let result: FetchResult

    var body: some View {
        switch result.payload {
        case .catalogTrack(let track): OnlineSongDetailView(track: track)
        case .catalogAlbum(let album): OnlineAlbumDetailView(album: album)
        case .catalogArtist(let artist): OnlineArtistCatalogView(artist: artist)
        case .mornye(let item): MornyeCollectionView(item: item)
        }
    }
}

struct FetchResultCover: View {
    let result: FetchResult
    let size: CGFloat

    var body: some View {
        FetchCoverView(
            url: result.coverURL,
            symbol: result.symbol,
            size: size,
            cornerRadius: result.kind == .artist ? size / 2 : max(8, size * 0.12)
        )
    }
}


// MARK: - Top result

struct FetchTopResultCard: View {
    let result: FetchResult

    var body: some View {
        Group {
            if result.kind == .track {
                content
            } else {
                NavigationLink { FetchResultDestination(result: result) } label: { content }
                    .buttonStyle(HomePressStyle())
            }
        }
        .padding(.horizontal, 16)
    }

    private var content: some View {
        HStack(spacing: 16) {
            FetchResultCover(result: result, size: 108)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 6) {
                Text(result.title)
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    Text(result.kindLabel)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.13), in: Capsule())
                    if !result.subtitle.isEmpty {
                        Text(result.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if result.kind == .track {
                    HStack(spacing: 10) {
                        FetchResultPreview(result: result, size: 36)
                        FetchResultDownload(result: result, size: 36)
                        Spacer(minLength: 0)
                        if case .catalogTrack = result.payload {
                            NavigationLink { FetchResultDestination(result: result) } label: {
                                Image(systemName: "info.circle")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.top, 4)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fetchCard()
        .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
    }
}


// MARK: - Song row

struct FetchResultTrackRow: View {
    let result: FetchResult

    var body: some View {
        HStack(spacing: 12) {
            label
            FetchResultPreview(result: result, size: 30)
            FetchResultDownload(result: result, size: 30)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var label: some View {
        if case .catalogTrack = result.payload {
            NavigationLink { FetchResultDestination(result: result) } label: { info }
                .buttonStyle(.plain)
        } else {
            info
        }
    }

    private var info: some View {
        HStack(spacing: 12) {
            FetchResultCover(result: result, size: 56)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(result.title)
                        .font(.headline)
                        .lineLimit(1)
                    if case .mornye(let item) = result.payload, item.isExplicit {
                        Image(systemName: "e.square.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var detail: String {
        switch result.payload {
        case .catalogTrack(let track):
            return [track.artistName, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case .mornye(let item):
            return [item.artist, item.quality, item.duration].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        default:
            return result.subtitle
        }
    }
}


// MARK: - Cards in a row

struct FetchResultCard: View {
    let result: FetchResult

    var body: some View {
        NavigationLink { FetchResultDestination(result: result) } label: {
            VStack(alignment: result.kind == .artist ? .center : .leading, spacing: 7) {
                FetchResultCover(result: result, size: result.kind == .artist ? 128 : 150)
                    .overlay {
                        if result.kind != .artist {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                        }
                    }
                VStack(alignment: result.kind == .artist ? .center : .leading, spacing: 1) {
                    Text(result.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !result.subtitle.isEmpty {
                        Text(result.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 150, alignment: result.kind == .artist ? .center : .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(HomePressStyle())
    }
}


// MARK: - Buttons

struct FetchResultPreview: View {
    let result: FetchResult
    var size: CGFloat = 30

    var body: some View {
        switch result.payload {
        case .catalogTrack(let track):
            FetchPreviewButton(key: result.id, title: track.title, artist: track.artistName, size: size)
        case .mornye(let item):
            FetchPreviewButton(key: result.id, title: item.title, artist: item.artist,
                               previewURL: item.previewURL, mornyeTrack: item.track, size: size)
        default:
            EmptyView()
        }
    }
}

struct FetchResultDownload: View {
    let result: FetchResult
    var size: CGFloat = 30

    var body: some View {
        switch result.payload {
        case .catalogTrack(let track):
            CatalogQuickDownloadButton(track: track, size: size)
        case .mornye(let item):
            MornyeDownloadButton(track: item)
                .frame(width: size, height: size)
        default:
            EmptyView()
        }
    }
}

/// Downloads a Spotify or YouTube Music song from the results, with the
/// download choices when a Mornye source downloads.
struct CatalogQuickDownloadButton: View {
    let track: OnlineMusicTrack
    var size: CGFloat = 30

    @State private var downloads = CatalogDownloads.shared
    @State private var manager = FetchManager.shared
    @Environment(\.mornyeAskDownload) private var ask

    var body: some View {
        let status = downloads.statusKey(track)
        if status == "catalog_downloaded", let song = downloads.localSong(track) {
            FetchInLibraryCheck(song: song, size: size) { redownload(replacing: song) }
        } else {
            downloadButton(status)
        }
    }

    /// Downloads the song again over the one in the library.
    private func redownload(replacing song: Song) {
        let track = track
        FetchDownloadChoice.gate(
            title: track.title, subtitle: track.artistName, coverURL: track.artworkURL, count: 1, ask: ask
        ) {
            await FetchReplacement.$songID.withValue(song.id) {
                _ = await CatalogDownloads.shared.enqueue([track])
            }
        }
    }

    private func downloadButton(_ status: String?) -> some View {
        let item = status == "catalog_queued" ? downloads.queueItem(track) : nil
        return Button {
            if let item = downloads.queueItem(track), item.queueState == .failed {
                manager.retry(item)
                return
            }
            FetchDownloadChoice.gate(
                title: track.title, subtitle: track.artistName, coverURL: track.artworkURL, count: 1, ask: ask
            ) {
                _ = await CatalogDownloads.shared.enqueue([track])
            }
        } label: {
            ZStack {
                switch status ?? "" {
                case "catalog_downloaded":
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case "catalog_download_failed":
                    Image(systemName: "arrow.clockwise.circle")
                        .foregroundStyle(.orange)
                case "catalog_queued":
                    if let progress = item?.status.progress, progress > 0 {
                        Circle()
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: max(0.04, progress))
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.25), value: progress)
                            .padding(3)
                    } else {
                        Image(systemName: "clock")
                            .foregroundStyle(.secondary)
                            .font(.system(size: size * 0.55, weight: .semibold))
                    }
                default:
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .font(.system(size: size * 0.8))
            .frame(width: size, height: size)
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.borderless)
        .disabled(status == "catalog_downloaded" || status == "catalog_queued" || downloads.busy)
        .accessibilityLabel(Text(LocalizedStringKey(status ?? "mornye_download")))
    }
}
