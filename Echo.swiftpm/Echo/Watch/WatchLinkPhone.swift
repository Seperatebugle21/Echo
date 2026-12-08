import Foundation
import UIKit
import CryptoKit
import WatchConnectivity

// MARK: - Echo on Apple Watch: the iPhone side
//
// Tells the Watch what plays here (so the Watch is a remote for the iPhone),
// sends the library and audio files, follows its commands, and keeps the
// playlists the user chose on the Watch.

@MainActor
@Observable
final class WatchLinkPhone: NSObject {
    static let shared = WatchLinkPhone()

    /// The Favorites list, sent to the Watch as a playlist.
    nonisolated static var favoritesID: UUID { WatchLink.favoritesID }

    private(set) var isPaired = false
    private(set) var isAppInstalled = false
    private(set) var isReachable = false
    /// What is on the Watch, as it last reported.
    private(set) var watchSongIDs: Set<UUID> = []
    private(set) var watchBytes: Int64 = 0
    /// Songs on their way to the Watch to keep, in order.
    private(set) var sendingIDs: [UUID] = []
    var sendingCount: Int { sendingIDs.count }

    /// Playlists whose songs stay on the Watch.
    var keptPlaylistIDs: Set<UUID> {
        didSet {
            UserDefaults.standard.set(keptPlaylistIDs.map(\.uuidString), forKey: Self.keptKey)
            // A playlist kept again sends the songs that were stopped before.
            let added = keptPlaylistIDs.subtracting(oldValue)
            if !added.isEmpty { unskip(songIDs(inPlaylists: added)) }
            // A playlist no longer kept: its songs still on their way stop, unless another kept playlist has them.
            let removed = oldValue.subtracting(keptPlaylistIDs)
            if !removed.isEmpty {
                let stillKept = Set(songIDs(inPlaylists: keptPlaylistIDs))
                let drop = songIDs(inPlaylists: removed).filter { !stillKept.contains($0) }
                if !drop.isEmpty { cancel(drop, skip: false) }
            }
            syncKeptPlaylists()
            pushContext(force: true)
        }
    }

    /// Songs whose transfer was stopped: kept playlists do not send them again.
    @ObservationIgnored private var skippedIDs: Set<UUID> {
        didSet { UserDefaults.standard.set(skippedIDs.map(\.uuidString), forKey: Self.skippedKey) }
    }

    @ObservationIgnored private var session: WCSession?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var lastSentState: WatchPhoneState?
    @ObservationIgnored private var lastContextState: WatchPhoneState?
    @ObservationIgnored private var lastContextDate = Date.distantPast
    @ObservationIgnored private var lastLiveDate = Date.distantPast
    @ObservationIgnored private var artwork: (id: UUID, data: Data)?
    @ObservationIgnored private var artworkLoading: UUID?
    @ObservationIgnored private var catalogRevision = UserDefaults.standard.string(forKey: WatchLinkPhone.revisionKey) ?? ""
    @ObservationIgnored private var catalogSignature = ""
    @ObservationIgnored private var catalogBuiltAt = Date.distantPast
    /// Songs whose cover is being made before they are sent.
    @ObservationIgnored private var preparing: [UUID: WatchFilePurpose] = [:]

    private static let keptKey = "watch.keptPlaylists"
    private static let skippedKey = "watch.skippedSongs"
    private static let revisionKey = "watch.catalogRevision"

    override init() {
        keptPlaylistIDs = Set((UserDefaults.standard.stringArray(forKey: Self.keptKey) ?? []).compactMap(UUID.init(uuidString:)))
        skippedIDs = Set((UserDefaults.standard.stringArray(forKey: Self.skippedKey) ?? []).compactMap(UUID.init(uuidString:)))
        super.init()
    }

    // MARK: Start

    func start() {
        guard WCSession.isSupported(), session == nil else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        self.session = session
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private var usable: WCSession? {
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return nil }
        return session
    }

    private func refreshStatus() {
        guard let session else { return }
        let activated = session.activationState == .activated
        let paired = activated && session.isPaired
        let installed = paired && session.isWatchAppInstalled
        if isPaired != paired { isPaired = paired }
        if isAppInstalled != installed { isAppInstalled = installed }
        if isReachable != (installed && session.isReachable) { isReachable = installed && session.isReachable }
        var sending = session.outstandingFileTransfers.compactMap(Self.download(in:))
        let listed = Set(sending)
        sending += preparing.filter { $0.value == .download && !listed.contains($0.key) }.map { $0.key }
        if sendingIDs != sending { sendingIDs = sending }
    }

    /// Once a second: the player's state while the Watch app is open, the library
    /// and kept playlists now and then.
    private func tick() {
        refreshStatus()
        guard usable != nil else { return }
        ticks += 1
        let state = makeState()
        if isReachable { sendLive(state) }
        pushContext(state: state)
        if ticks % 10 == 1 {
            updateCatalogIfNeeded()
            syncKeptPlaylists()
        }
    }

    // MARK: Player state

    private func makeState() -> WatchPhoneState {
        let player = AudioPlayerManager.shared
        let song = player.currentSong
        return WatchPhoneState(
            songID: song?.id,
            title: song?.title ?? "",
            artist: song?.artist ?? "",
            isPlaying: player.isPlaying,
            elapsed: player.currentTime,
            duration: player.duration,
            shuffle: player.shuffleEnabled,
            repeatMode: Self.watchRepeat(player.repeatMode),
            isFavorite: song.map { MusicLibraryManager.shared.favoriteSongIDs.contains($0.id) } ?? false,
            sendingIDs: sendingIDs,
            sentAt: Date(),
            accentHex: UserDefaults.standard.string(forKey: EchoAccentColor.storageKey) ?? EchoAccentColor.defaultHex,
            catalogRevision: catalogRevision,
            keptPlaylistIDs: Array(keptPlaylistIDs)
        )
    }

    /// Whether the Watch would show something different from `old`.
    private static func differs(_ state: WatchPhoneState, from old: WatchPhoneState?) -> Bool {
        guard let old else { return true }
        if state.songID != old.songID || state.isPlaying != old.isPlaying || state.shuffle != old.shuffle
            || state.repeatMode != old.repeatMode || state.isFavorite != old.isFavorite || state.sendingIDs != old.sendingIDs
            || state.title != old.title || state.accentHex != old.accentHex || state.catalogRevision != old.catalogRevision
            || Set(state.keptPlaylistIDs) != Set(old.keptPlaylistIDs) || abs(state.duration - old.duration) > 1 {
            return true
        }
        // A seek: the position no longer follows from the last update.
        return abs(old.elapsed(at: state.sentAt) - state.elapsed) > 1.5
    }

    private func stateMessage(_ state: WatchPhoneState) -> [String: Any] {
        var message = WatchLink.message(.state, state)
        if let songID = state.songID {
            if let artwork, artwork.id == songID {
                message[WatchLink.artworkKey] = artwork.data
                message[WatchLink.artworkIDKey] = songID.uuidString
            } else {
                loadArtwork(for: songID)
            }
        }
        return message
    }

    private func sendLive(_ state: WatchPhoneState, force: Bool = false) {
        guard let session = usable, session.isReachable else { return }
        // Changes right away; otherwise a refresh every few seconds keeps the time right.
        guard force || Self.differs(state, from: lastSentState) || Date().timeIntervalSince(lastLiveDate) > 5 else { return }
        let artworkSent = lastSentState?.songID == state.songID && artwork?.id == state.songID
        var message = stateMessage(state)
        if artworkSent && !force { message[WatchLink.artworkKey] = nil }
        lastSentState = state
        lastLiveDate = Date()
        session.sendMessage(message, replyHandler: nil, errorHandler: nil)
    }

    /// The latest state, for when the Watch app opens.
    private func pushContext(state: WatchPhoneState? = nil, force: Bool = false) {
        guard let session = usable else { return }
        let state = state ?? makeState()
        let changed = lastContextState?.songID != state.songID || lastContextState?.isPlaying != state.isPlaying
            || lastContextState?.catalogRevision != state.catalogRevision || lastContextState?.accentHex != state.accentHex
            || lastContextState?.sendingIDs != state.sendingIDs
        guard force || changed || Date().timeIntervalSince(lastContextDate) > 30 else { return }
        lastContextState = state
        lastContextDate = Date()
        try? session.updateApplicationContext(stateMessage(state))
    }

    /// A small cover for the Watch, made off the main thread.
    private func loadArtwork(for songID: UUID) {
        guard artworkLoading != songID else { return }
        artworkLoading = songID
        Task {
            let data = await Self.thumbnail(for: songID, pixels: 240)
            guard self.artworkLoading == songID else { return }
            self.artworkLoading = nil
            guard let data else { return }
            self.artwork = (songID, data)
            if self.lastSentState?.songID == songID { self.sendLive(self.makeState(), force: true) }
            self.pushContext(force: true)
        }
    }

    nonisolated private static func thumbnail(for songID: UUID, pixels: CGFloat) async -> Data? {
        await Task.detached(priority: .utility) {
            let store = SongArtworkStore.shared
            guard let data = store.data(for: songID, kind: .image) ?? store.data(for: songID, kind: .cover),
                  let image = UIImage(data: data),
                  let small = image.preparingThumbnail(of: CGSize(width: pixels, height: pixels))
            else { return nil }
            return small.jpegData(compressionQuality: 0.7)
        }.value
    }

    // MARK: Library

    private func updateCatalogIfNeeded() {
        guard let session = usable else { return }
        let library = MusicLibraryManager.shared
        let signature = "\(library.songRevision)|\(library.favoriteSongIDs.count)|" + library.playlists
            .map { "\($0.id)\($0.name)\($0.songIDs.count)\($0.smartDefinition == nil ? 0 : 1)" }.joined(separator: ",")
        // Smart playlists change with time as well: rebuilt every ten minutes.
        guard signature != catalogSignature || Date().timeIntervalSince(catalogBuiltAt) > 600 else { return }
        catalogSignature = signature
        catalogBuiltAt = Date()

        let songs = library.songs
            .filter { $0.podcastEpisodeID == nil }
            .map { WatchSong(id: $0.id, title: $0.title, artist: $0.artist, album: $0.album) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let known = Set(songs.map(\.id))
        var playlists: [WatchPlaylist] = []
        let favorites = library.favoriteSongIDs.filter(known.contains)
        if !favorites.isEmpty {
            playlists.append(WatchPlaylist(id: Self.favoritesID, name: String(localized: "contentview_favorites"), songIDs: favorites))
        }
        for playlist in library.playlists {
            let ids = library.songs(in: playlist).map(\.id).filter(known.contains)
            playlists.append(WatchPlaylist(id: playlist.id, name: playlist.displayName(), songIDs: ids))
        }
        var catalog = WatchCatalog(revision: "", songs: songs, playlists: playlists)
        let digest = SHA256.hash(data: WatchLink.encode(catalog))
        let revision = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        guard revision != catalogRevision || !hasCatalogOnWatch(session) else { return }
        catalog.revision = revision

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("EchoWatch", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("catalog-\(revision).json")
        guard (try? WatchLink.encode(catalog).write(to: file, options: .atomic)) != nil else { return }
        // An older catalog still on its way is replaced.
        for transfer in session.outstandingFileTransfers where transfer.file.metadata?[WatchLink.kindKey] as? String == WatchLink.Kind.catalog.rawValue {
            transfer.cancel()
        }
        session.transferFile(file, metadata: [WatchLink.kindKey: WatchLink.Kind.catalog.rawValue, "revision": revision])
        catalogRevision = revision
        UserDefaults.standard.set(revision, forKey: Self.revisionKey)
        pushContext(force: true)
    }

    /// The Watch reports the catalog it has through its device state; until then, sending is safest.
    @ObservationIgnored private var watchCatalogRevision: String?

    private func hasCatalogOnWatch(_ session: WCSession) -> Bool {
        watchCatalogRevision == catalogRevision
    }

    // MARK: Sending songs

    /// Sends songs to the Watch to keep.
    func send(_ songs: [Song]) {
        let ids = songs.map(\.id)
        unskip(ids)
        transfer(ids, purpose: .download)
    }

    /// Stops sending songs to the Watch; nil stops all of them. Skipped songs are
    /// not sent again for kept playlists.
    func cancel(_ ids: [UUID]? = nil, skip: Bool = true) {
        guard let session else { return }
        let wanted = ids.map { Set($0) }
        var stopped: [UUID] = []
        for transfer in session.outstandingFileTransfers {
            guard let id = Self.download(in: transfer), wanted?.contains(id) ?? true else { continue }
            transfer.cancel()
            stopped.append(id)
        }
        for (id, purpose) in preparing where purpose == .download && (wanted?.contains(id) ?? true) {
            preparing[id] = nil
            stopped.append(id)
        }
        let all = skip ? Set(stopped).union(wanted ?? []) : Set(stopped)
        guard !all.isEmpty else { return }
        if skip { skippedIDs.formUnion(all) }
        if usable != nil { session.transferUserInfo(WatchLink.message(.cancelled, Array(all))) }
        refreshStatus()
        sendLive(makeState(), force: true)
        pushContext(force: true)
    }

    private func unskip(_ ids: [UUID]) {
        guard !skippedIDs.isDisjoint(with: ids) else { return }
        skippedIDs.subtract(ids)
    }

    private func songIDs(inPlaylists ids: Set<UUID>) -> [UUID] {
        let library = MusicLibraryManager.shared
        var result: [UUID] = []
        if ids.contains(Self.favoritesID) { result += library.favoriteSongIDs }
        for playlist in library.playlists where ids.contains(playlist.id) {
            result += library.songs(in: playlist).map(\.id)
        }
        return result
    }

    /// The song a transfer sends to keep, if it is one.
    nonisolated private static func download(in transfer: WCSessionFileTransfer) -> UUID? {
        guard let info = WatchLink.decode(WatchSongFile.self, from: transfer.file.metadata?[WatchLink.payloadKey]),
              info.purpose == .download else { return nil }
        return info.song.id
    }

    nonisolated private static func watchRepeat(_ mode: RepeatMode) -> WatchRepeat {
        switch mode {
        case .off: return .off
        case .all: return .all
        case .one: return .one
        }
    }

    func send(playlist: Playlist) {
        send(MusicLibraryManager.shared.songs(in: playlist))
    }

    /// Deletes songs from the Watch.
    func remove(_ ids: [UUID]) {
        guard let session = usable, !ids.isEmpty else { return }
        // Not sent yet: no longer needed.
        let set = Set(ids)
        for transfer in session.outstandingFileTransfers {
            if let info = WatchLink.decode(WatchSongFile.self, from: transfer.file.metadata?[WatchLink.payloadKey]), set.contains(info.song.id) {
                transfer.cancel()
            }
        }
        session.transferUserInfo(WatchLink.message(.remove, ids))
        watchSongIDs.subtract(set)
        refreshStatus()
    }

    func removeAll() {
        remove(Array(watchSongIDs))
    }

    private func transfer(_ ids: [UUID], purpose: WatchFilePurpose) {
        guard let session = usable else { return }
        let library = MusicLibraryManager.shared
        let byID = Dictionary(library.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let underway = Set(session.outstandingFileTransfers.compactMap {
            WatchLink.decode(WatchSongFile.self, from: $0.file.metadata?[WatchLink.payloadKey])?.song.id
        })
        var jobs: [(Song, URL)] = []
        for id in ids where !underway.contains(id) && preparing[id] == nil {
            if purpose == .download, watchSongIDs.contains(id) { continue }
            guard let song = byID[id], let url = library.getURL(for: song),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            jobs.append((song, url))
        }
        guard !jobs.isEmpty else { return }
        for job in jobs { preparing[job.0.id] = purpose }
        if purpose == .download { refreshStatus() }
        Task {
            for (song, url) in jobs {
                // Stopped while waiting: not sent.
                guard self.preparing[song.id] != nil else { continue }
                let cover = await Self.thumbnail(for: song.id, pixels: 240)
                guard self.preparing.removeValue(forKey: song.id) != nil else { continue }
                guard let session = self.usable else { continue }
                let info = WatchSongFile(song: WatchSong(id: song.id, title: song.title, artist: song.artist, album: song.album), purpose: purpose)
                var metadata: [String: Any] = [WatchLink.kindKey: WatchLink.Kind.song.rawValue, WatchLink.payloadKey: WatchLink.encode(info)]
                if let cover { metadata[WatchLink.artworkKey] = cover }
                session.transferFile(url, metadata: metadata)
            }
            self.refreshStatus()
        }
    }

    /// Songs of the kept playlists that are not on the Watch yet, a batch at a time.
    private func syncKeptPlaylists() {
        guard let session = usable, !keptPlaylistIDs.isEmpty else { return }
        let library = MusicLibraryManager.shared
        var wanted: [UUID] = []
        if keptPlaylistIDs.contains(Self.favoritesID) { wanted += library.favoriteSongIDs }
        for playlist in library.playlists where keptPlaylistIDs.contains(playlist.id) {
            wanted += library.songs(in: playlist).map(\.id)
        }
        let underway = session.outstandingFileTransfers.count
        guard underway < 20 else { return }
        var seen = Set<UUID>()
        let missing = wanted.filter { !watchSongIDs.contains($0) && !skippedIDs.contains($0) && seen.insert($0).inserted }
        transfer(Array(missing.prefix(20 - underway)), purpose: .download)
    }

    // MARK: Commands from the Watch

    private func handle(_ command: WatchCommand) {
        let player = AudioPlayerManager.shared
        let library = MusicLibraryManager.shared
        switch command {
        case .togglePlayPause:
            player.togglePlayPause()
        case .next:
            player.next()
        case .previous:
            player.previous()
        case .seek(let time):
            player.seek(to: time)
        case .play(let ids, let start, let shuffle):
            let byID = Dictionary(library.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var songs = ids.compactMap { byID[$0] }
            guard !songs.isEmpty else { break }
            var first = songs[min(max(0, start), songs.count - 1)]
            if shuffle {
                songs.shuffle()
                first = songs[0]
            }
            guard let url = library.getURL(for: first) else { break }
            player.play(song: first, url: url, queue: songs)
            player.allSongs = library.songs
            player.fillAutoNext(from: library.songs)
        case .requestState:
            break
        case .requestSongs(let ids, let purpose):
            if purpose == .download { unskip(ids) }
            transfer(ids, purpose: purpose)
        case .keepPlaylist(let id, let keep):
            if keep { keptPlaylistIDs.insert(id) } else { keptPlaylistIDs.remove(id) }
        case .setShuffle(let on):
            player.setShuffle(on)
        case .setRepeat(let mode):
            // Through toggleRepeat, which also updates the song that follows.
            for _ in 0..<3 where Self.watchRepeat(player.repeatMode) != mode { player.toggleRepeat() }
        case .setFavorite(let id, let favorite):
            if let song = library.songs.first(where: { $0.id == id }), library.favoriteSongIDs.contains(id) != favorite {
                library.toggleFavorite(song)
            }
        case .cancelTransfers(let ids):
            cancel(ids.isEmpty ? nil : ids)
        }
        // The Watch sees the result straight away.
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            self.sendLive(self.makeState(), force: true)
        }
    }

    private func receive(_ dictionary: [String: Any]) {
        switch WatchLink.kindOf(dictionary) {
        case .command:
            if let command = WatchLink.decode(WatchCommand.self, from: dictionary[WatchLink.payloadKey]) { handle(command) }
        case .device:
            if let device = WatchLink.decode(WatchDeviceState.self, from: dictionary[WatchLink.payloadKey]) {
                watchSongIDs = Set(device.downloadedIDs)
                watchBytes = device.bytes
            }
            watchCatalogRevision = dictionary["catalogRevision"] as? String
        default:
            break
        }
    }
}

// MARK: - WCSessionDelegate

extension WatchLinkPhone: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in
            self.refreshStatus()
            if !context.isEmpty { self.receive(context) }
            self.updateCatalogIfNeeded()
            self.pushContext(force: true)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Another Watch was chosen: talk to that one.
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshStatus()
            self.updateCatalogIfNeeded()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.refreshStatus()
            if self.isReachable { self.sendLive(self.makeState(), force: true) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let data = message[WatchLink.payloadKey] as? Data
        let kind = message[WatchLink.kindKey] as? String
        Task { @MainActor in self.receive(Self.rebuild(kind: kind, payload: data)) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message[WatchLink.payloadKey] as? Data
        let kind = message[WatchLink.kindKey] as? String
        Task { @MainActor in
            self.receive(Self.rebuild(kind: kind, payload: data))
            replyHandler(WatchLink.message(.state, self.makeState()))
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        let data = userInfo[WatchLink.payloadKey] as? Data
        let kind = userInfo[WatchLink.kindKey] as? String
        Task { @MainActor in self.receive(Self.rebuild(kind: kind, payload: data)) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext[WatchLink.payloadKey] as? Data
        let kind = applicationContext[WatchLink.kindKey] as? String
        let revision = applicationContext["catalogRevision"] as? String
        Task { @MainActor in
            var dictionary = Self.rebuild(kind: kind, payload: data)
            dictionary["catalogRevision"] = revision
            self.receive(dictionary)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        Task { @MainActor in self.refreshStatus() }
    }

    nonisolated private static func rebuild(kind: String?, payload: Data?) -> [String: Any] {
        var dictionary: [String: Any] = [:]
        dictionary[WatchLink.kindKey] = kind
        dictionary[WatchLink.payloadKey] = payload
        return dictionary
    }
}
