import ImageIO
import SwiftUI

// ============================================================
// MARK: - Finding a better cover
// ============================================================
//
// From a song's options: looks for its album's cover in Apple Music's and
// Deezer's catalogs, at the largest size each serves, and puts the chosen
// one on the song — and, if wanted, on the rest of its album.

struct SongArtworkSearchView: View {

    let song: Song
    /// Called once a cover was put on the song.
    var onApplied: () -> Void = {}

    @Environment(MusicLibraryManager.self) private var library
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var searchedQuery = ""
    @State private var candidates: [SongArtworkCandidate] = []
    @State private var searching = false
    @State private var wholeAlbum = true
    @State private var applying: SongArtworkCandidate.ID?
    @State private var applied: String?
    @State private var failed = false
    @State private var currentSize: CGSize?

    private var albumSongs: [Song] {
        guard let album = song.album, !album.trimmingCharacters(in: .whitespaces).isEmpty else { return [song] }
        let destination = LibraryAlbumDestination(name: album, artist: song.artist)
        let found = library.songs.filter { $0.id == song.id || LibraryAlbums.contains($0, in: destination) }
        return found.isEmpty ? [song] : found
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    searchField
                    if albumSongs.count > 1 {
                        Toggle(isOn: $wholeAlbum) {
                            Text(String(format: EchoLocalization.string("song_artwork_whole_album"), albumSongs.count))
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 4)
                    }
                    results
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text("song_artwork_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action_cancel") { dismiss() }
                }
            }
            .overlay(alignment: .bottom) { banner }
        }
        .task {
            if query.isEmpty { query = Self.defaultQuery(for: song) }
            currentSize = await Task.detached(priority: .userInitiated) { [song] in
                song.coverData.flatMap(SongArtworkSearch.pixelSize)
            }.value
            await search()
        }
        .sensoryFeedback(.success, trigger: applied)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            SongCoverImage(song: song, pixels: 240)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.album?.isEmpty == false ? song.album! : song.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(currentLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    private var currentLabel: String {
        guard let currentSize else { return EchoLocalization.string("song_artwork_none") }
        return String(format: EchoLocalization.string("song_artwork_current"), Self.sizeText(currentSize))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(EchoLocalization.string("song_artwork_search_prompt"), text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
            if searching {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color.primary.opacity(0.07), in: Capsule())
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if searching && candidates.isEmpty {
            HStack { Spacer(); ProgressView(); Spacer() }
                .padding(.top, 40)
        } else if candidates.isEmpty && !searchedQuery.isEmpty {
            ContentUnavailableView(
                LocalizedStringKey("song_artwork_no_results"),
                systemImage: "photo.on.rectangle.angled",
                description: Text("song_artwork_no_results_hint")
            )
            .padding(.top, 20)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 18) {
                ForEach(candidates) { candidate in
                    Button { apply(candidate) } label: {
                        SongArtworkTile(candidate: candidate, busy: applying == candidate.id)
                    }
                    .buttonStyle(HomePressStyle())
                    .disabled(applying != nil)
                }
            }
        }
    }

    @ViewBuilder
    private var banner: some View {
        if let applied {
            Label(String(format: EchoLocalization.string("song_artwork_updated"), applied), systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if failed {
            Label("song_artwork_failed", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Work

    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        searching = true
        defer { searching = false }
        let found = await SongArtworkSearch.candidates(
            term: term,
            wantedAlbum: song.album ?? song.title,
            wantedArtist: song.artist
        )
        withAnimation(.snappy) {
            candidates = found
            searchedQuery = term
        }
    }

    private func apply(_ candidate: SongArtworkCandidate) {
        applying = candidate.id
        failed = false
        Task {
            let result = await SongArtworkSearch.download(candidate)
            applying = nil
            guard let result else {
                withAnimation(.snappy) { failed = true }
                return
            }
            let (data, size) = result
            let ids = Set(wholeAlbum ? albumSongs.map(\.id) : [song.id])
            var updated = library.songs
            for index in updated.indices where ids.contains(updated[index].id) {
                updated[index].coverData = data
            }
            library.songs = updated
            if let playing = audioPlayer.currentSong, ids.contains(playing.id),
               let fresh = updated.first(where: { $0.id == playing.id }) {
                audioPlayer.currentSong = fresh
                audioPlayer.updateNowPlaying()
            }
            withAnimation(.snappy) { applied = Self.sizeText(size) }
            try? await Task.sleep(for: .seconds(1.1))
            onApplied()
            dismiss()
        }
    }

    // MARK: Helpers

    static func defaultQuery(for song: Song) -> String {
        let album = song.album?.trimmingCharacters(in: .whitespaces) ?? ""
        return "\(song.artist) \(album.isEmpty ? song.title : album)"
            .trimmingCharacters(in: .whitespaces)
    }

    static func sizeText(_ size: CGSize) -> String {
        "\(Int(size.width)) × \(Int(size.height))"
    }
}


/// One cover found in a catalog.
struct SongArtworkCandidate: Identifiable, Hashable {
    let id: String
    let album: String
    let artist: String
    let source: String
    /// The largest size the catalog serves, as shown on the tile.
    let maxPixels: Int
    let thumbnailURL: URL
    /// Largest first; the next one is tried when one fails.
    let fullURLs: [URL]
    let score: Int
}

private struct SongArtworkTile: View {
    let candidate: SongArtworkCandidate
    let busy: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Color.primary.opacity(0.06)
                AsyncImage(url: candidate.thumbnailURL) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if phase.error != nil {
                        Image(systemName: "photo").font(.title).foregroundStyle(.secondary)
                    }
                }
                if busy {
                    Color.black.opacity(0.35)
                    ProgressView().tint(.white)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.album)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(candidate.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(String(format: EchoLocalization.string("song_artwork_up_to"), candidate.source, candidate.maxPixels))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}


// MARK: - Catalog lookups

enum SongArtworkSearch {

    /// Covers from Apple Music and Deezer, best match first.
    static func candidates(term: String, wantedAlbum: String, wantedArtist: String) async -> [SongArtworkCandidate] {
        async let apple = appleCandidates(term: term, wantedAlbum: wantedAlbum, wantedArtist: wantedArtist)
        async let deezer = deezerCandidates(term: term, wantedAlbum: wantedAlbum, wantedArtist: wantedArtist)
        let all = await apple + deezer
        var seen = Set<String>()
        return all
            .sorted { $0.score > $1.score }
            .filter { seen.insert($0.id).inserted }
    }

    /// Downloads the largest version that loads, with its pixel size.
    static func download(_ candidate: SongArtworkCandidate) async -> (Data, CGSize)? {
        for url in candidate.fullURLs {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count > 1_000,
                  let size = pixelSize(data) else { continue }
            return (data, size)
        }
        return nil
    }

    /// The image's size in pixels, read from its header without decoding it.
    static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    private static func score(album: String, artist: String, wantedAlbum: String, wantedArtist: String, order: Int) -> Int {
        let album = AppleCatalogArtwork.normalize(album)
        let artist = AppleCatalogArtwork.normalize(artist)
        let wantedAlbum = AppleCatalogArtwork.normalize(wantedAlbum)
        let wantedArtist = AppleCatalogArtwork.normalize(wantedArtist)
        var score = 0
        if !wantedAlbum.isEmpty {
            if album == wantedAlbum { score += 100 }
            else if album.contains(wantedAlbum) || wantedAlbum.contains(album) { score += 50 }
        }
        if !wantedArtist.isEmpty, !artist.isEmpty,
           artist.contains(wantedArtist) || wantedArtist.contains(artist) { score += 60 }
        return score - order
    }

    private static func fetch(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // Apple Music (the iTunes Search API): covers up to 3000 pixels.

    private struct AppleResponse: Decodable {
        struct Item: Decodable {
            let collectionId: Int?
            let collectionName: String?
            let artistName: String?
            let artworkUrl100: String?
        }
        let results: [Item]
    }

    private static func appleCandidates(term: String, wantedAlbum: String, wantedArtist: String) async -> [SongArtworkCandidate] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "12"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components.url, let data = await fetch(url),
              let decoded = try? JSONDecoder().decode(AppleResponse.self, from: data) else { return [] }
        return decoded.results.enumerated().compactMap { order, item in
            guard let small = item.artworkUrl100, small.contains("100x100"),
                  let thumbnail = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")) else { return nil }
            let full = ["3000x3000", "1500x1500"].compactMap { URL(string: small.replacingOccurrences(of: "100x100", with: $0)) }
            let album = item.collectionName ?? ""
            let artist = item.artistName ?? ""
            return SongArtworkCandidate(
                id: "apple|\(item.collectionId.map(String.init) ?? small)",
                album: album, artist: artist, source: "Apple Music", maxPixels: 3000,
                thumbnailURL: thumbnail, fullURLs: full,
                score: score(album: album, artist: artist, wantedAlbum: wantedAlbum, wantedArtist: wantedArtist, order: order) + 1
            )
        }
    }

    // Deezer: covers up to 1800 pixels.

    private struct DeezerResponse: Decodable {
        struct Item: Decodable {
            struct Artist: Decodable { let name: String? }
            let id: Int?
            let title: String?
            let artist: Artist?
            let cover_xl: String?
            let cover_big: String?
        }
        let data: [Item]?
    }

    private static func deezerCandidates(term: String, wantedAlbum: String, wantedArtist: String) async -> [SongArtworkCandidate] {
        var components = URLComponents(string: "https://api.deezer.com/search/album")!
        components.queryItems = [
            URLQueryItem(name: "q", value: term),
            URLQueryItem(name: "limit", value: "10")
        ]
        guard let url = components.url, let data = await fetch(url),
              let decoded = try? JSONDecoder().decode(DeezerResponse.self, from: data) else { return [] }
        return (decoded.data ?? []).enumerated().compactMap { order, item in
            guard let xl = item.cover_xl, let xlURL = URL(string: xl) else { return nil }
            let thumbnail = item.cover_big.flatMap(URL.init(string:)) ?? xlURL
            var full: [URL] = []
            if xl.contains("1000x1000"), let large = URL(string: xl.replacingOccurrences(of: "1000x1000", with: "1800x1800")) {
                full.append(large)
            }
            full.append(xlURL)
            let album = item.title ?? ""
            let artist = item.artist?.name ?? ""
            return SongArtworkCandidate(
                id: "deezer|\(item.id.map(String.init) ?? xl)",
                album: album, artist: artist, source: "Deezer", maxPixels: full.count > 1 ? 1800 : 1000,
                thumbnailURL: thumbnail, fullURLs: full,
                score: score(album: album, artist: artist, wantedAlbum: wantedAlbum, wantedArtist: wantedArtist, order: order)
            )
        }
    }
}
