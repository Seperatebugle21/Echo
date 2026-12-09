import Foundation
import Observation

/// Takes over what someone shared: songs already in the library are used as
/// they are, the rest come straight from the sending phone on the same Wi-Fi,
/// and whatever cannot come over that way is downloaded through Fetch.
@MainActor @Observable
final class EchoShareReceiver {
    enum TrackState: Equatable {
        case inLibrary, waiting, transferring, received, needsDownload, queued, failed
    }
    enum Phase: Equatable {
        /// Some songs still need a download; waiting for the source to be picked.
        case connecting, ready, importing, choosing, done
    }

    private(set) var payload: EchoSharePayload
    private(set) var states: [TrackState]
    private(set) var phase: Phase = .connecting
    /// Reached the sending phone: the songs come over directly.
    private(set) var direct = false
    private(set) var received = 0
    private(set) var queued = 0
    private(set) var failed = 0
    private(set) var playlist: Playlist?
    @ObservationIgnored private var reachable: (address: String, host: EchoSharePayload.Host)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pendingDownloads: [(index: Int, track: OnlineMusicTrack)] = []
    /// Shows Fetch's "download via" choice (iOS asks which source to use).
    @ObservationIgnored var askDownload: ((MornyeDownloadRequest) -> Void)?

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 900
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    init(payload: EchoSharePayload) {
        self.payload = payload
        states = Array(repeating: .waiting, count: payload.tracks.count)
        markLibrarySongs()
    }

    var missingCount: Int { states.filter { $0 == .waiting }.count }
    var progress: Double {
        guard !states.isEmpty else { return 0 }
        return Double(states.filter { $0 != .waiting && $0 != .transferring && $0 != .needsDownload }.count) / Double(states.count)
    }

    private func markLibrarySongs() {
        let library = MusicLibraryManager.shared
        states = payload.tracks.map { library.songMatching(title: $0.title, artist: $0.artist) == nil ? .waiting : .inLibrary }
    }

    /// Looks for the sending phone; when found, its list holds every song.
    func connect() async {
        defer { if phase == .connecting { phase = .ready } }
        guard let host = payload.host else { return }
        for address in host.addresses {
            guard let url = host.url(address, "list") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 4
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let full = try? JSONDecoder().decode(EchoSharePayload.self, from: data) else { continue }
            var updated = full
            updated.host = host
            payload = updated
            reachable = (address, host)
            direct = true
            markLibrarySongs()
            return
        }
    }

    /// Adds everything to the library; a shared playlist becomes a playlist here.
    func start() {
        guard phase == .ready else { return }
        phase = .importing
        let library = MusicLibraryManager.shared
        if payload.kind == .playlist {
            playlist = library.createPlaylist(name: payload.name)
        }
        task = Task { [weak self] in
            await self?.run()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if phase == .importing { phase = .done }
    }

    private func run() async {
        let library = MusicLibraryManager.shared
        var fetchTracks: [(index: Int, track: OnlineMusicTrack)] = []
        for index in payload.tracks.indices {
            if Task.isCancelled { break }
            let track = payload.tracks[index]
            if let song = library.songMatching(title: track.title, artist: track.artist) {
                states[index] = .inLibrary
                add(song)
                continue
            }
            if direct, let reachable {
                states[index] = .transferring
                if let song = await receive(index: index, track: track, from: reachable.host, address: reachable.address) {
                    states[index] = .received
                    received += 1
                    add(song)
                    continue
                }
            }
            states[index] = .transferring
            if let online = await Self.match(track) {
                fetchTracks.append((index, online))
                states[index] = .needsDownload
            } else {
                states[index] = .failed
                failed += 1
            }
        }
        pendingDownloads = fetchTracks
        if fetchTracks.isEmpty {
            phase = .done
        } else {
            phase = .choosing
            downloadRest()
        }
    }

    var downloadCount: Int { pendingDownloads.count }

    /// Downloads what could not come over directly, through the source picked in Fetch's sheet.
    func downloadRest() {
        let pending = pendingDownloads
        guard !pending.isEmpty else { return }
        let playlistID = playlist?.id
        FetchDownloadChoice.gate(
            title: payload.name,
            subtitle: payload.subtitle,
            coverURL: pending.first?.track.artworkURL,
            count: pending.count,
            ask: askDownload
        ) { [weak self] in
            guard let self, !self.pendingDownloads.isEmpty else { return }
            self.pendingDownloads = []
            let result = await CatalogDownloads.shared.enqueue(pending.map(\.track), playlistID: playlistID)
            for entry in pending { self.states[entry.index] = .queued }
            self.queued += result.queued + result.existing
            self.failed += result.failed
            self.phase = .done
        }
    }

    private func add(_ song: Song) {
        guard let playlist else { return }
        MusicLibraryManager.shared.addSong(song, to: playlist)
    }

    /// Copies one song from the sending phone into the library.
    private func receive(index: Int, track: EchoShareTrack, from host: EchoSharePayload.Host, address: String) async -> Song? {
        guard let url = host.url(address, "song/\(index)") else { return nil }
        do {
            let (temporary, response) = try await session.download(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let ext = (http.value(forHTTPHeaderField: "X-Echo-Extension") ?? "mp3")
                .lowercased().filter { $0.isLetter || $0.isNumber }
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let base = Self.safeFileName("\(track.artist) - \(track.title)")
            var fileName = "\(base).\(ext.isEmpty ? "mp3" : ext)"
            var counter = 2
            let library = MusicLibraryManager.shared
            while FileManager.default.fileExists(atPath: documents.appendingPathComponent(fileName).path)
                    || library.songs.contains(where: { $0.fileName == fileName }) {
                fileName = "\(base) (\(counter)).\(ext.isEmpty ? "mp3" : ext)"
                counter += 1
            }
            try FileManager.default.moveItem(at: temporary, to: documents.appendingPathComponent(fileName))
            var cover: Data?
            if let coverURL = host.url(address, "cover/\(index)"),
               let (data, coverResponse) = try? await session.data(from: coverURL),
               (coverResponse as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty {
                cover = data
            }
            var song = Song(title: track.title, artist: track.artist, fileName: fileName, album: track.album, coverData: cover)
            song.tagsInspected = true
            library.songs.append(song)
            return library.song(withID: song.id) ?? song
        } catch {
            return nil
        }
    }

    private static func safeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = name.components(separatedBy: invalid).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String((cleaned.isEmpty ? "Song" : cleaned).prefix(120))
    }

    /// The closest YouTube Music song, to download through Fetch.
    private static func match(_ track: EchoShareTrack) async -> OnlineMusicTrack? {
        guard let results = try? await YouTubeMusicMetadata.shared.searchCatalog(query: "\(track.title) \(track.artist)") else { return nil }
        let title = EchoTaste.key(track.title), artist = EchoTaste.key(track.artist)
        func score(_ candidate: OnlineMusicTrack) -> Int {
            var value = 0
            let candidateTitle = EchoTaste.key(candidate.title), candidateArtist = EchoTaste.key(candidate.artistName)
            if candidateTitle == title { value += 4 } else if candidateTitle.contains(title) || title.contains(candidateTitle) { value += 2 }
            if candidateArtist == artist { value += 3 } else if candidateArtist.contains(artist) || artist.contains(candidateArtist) { value += 1 }
            return value
        }
        return results.tracks.prefix(8).max { score($0) < score($1) }.flatMap { score($0) >= 3 ? $0 : nil }
            ?? results.tracks.first
    }
}

/// Where an incoming share waits to be shown, from a link or a scan.
@MainActor @Observable
final class EchoShareInbox {
    static let shared = EchoShareInbox()
    var incoming: EchoSharePayload?

    func handle(_ url: URL) -> Bool {
        guard let payload = EchoShareLink.decode(url) else { return false }
        incoming = payload
        return true
    }
}
