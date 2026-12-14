import Foundation
import Observation
import UIKit
import UserNotifications

// ============================================================
// MARK: - Playlists on all your devices
// ============================================================
//
// Echo Online → "Playlists on all devices" (off by default). When it is on, every
// playlist on this device goes up to the account (table `account_playlists`,
// Documentation/EchoOnline.sql) with its songs, and every playlist of the account
// shows up here. Songs this device does not have stay in the playlist with a
// download button (`Playlist.accountTracks`).
//
// Each device syncs when it is online. A playlist that already exists on the
// account with the same name and the same songs is linked, never uploaded twice.
// The same name with other songs is a conflict: the user merges them (all songs,
// none twice), keeps both, or keeps this one off the account; until then it shows
// a warning with the reason and "Try again".
//
// Changes are merged three ways against what both sides had at the last sync,
// so a song added on one device and another removed on a second both stick.

@MainActor @Observable
final class AccountPlaylistSync {
    static let shared = AccountPlaylistSync()

    /// Why a playlist on this device is not on the account.
    enum Issue: Equatable {
        /// The account has a playlist with this name and other songs; the user decides.
        case conflict(remote: UUID)
        /// The user chose to keep it on this device only.
        case excluded
        /// Uploading or updating failed.
        case failed(String)
    }

    struct Conflict: Identifiable, Equatable {
        /// The playlist on this device.
        let id: UUID
        let remoteID: UUID
        let name: String
        let localCount: Int
        let remoteCount: Int
        /// Songs only this device has, and only the account has.
        let onlyHere: Int
        let onlyOnline: Int
        let remoteDevice: String
    }

    private(set) var isEnabled = false
    private(set) var isSyncing = false
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var issues: [UUID: Issue] = [:]
    private(set) var conflicts: [UUID: Conflict] = [:]
    /// The conflict asked about now (a sheet over the whole app).
    var prompt: Conflict?
    /// Songs (by key) whose download was asked for in this session.
    private(set) var requested: Set<String> = []

    @ObservationIgnored private var running = false
    @ObservationIgnored private var lastRun = Date.distantPast
    @ObservationIgnored private var lastFingerprint = ""
    @ObservationIgnored private var prompted: Set<UUID> = []

    private init() {
        loadEnabled()
    }

    private var library: MusicLibraryManager { MusicLibraryManager.shared }
    private var online: EchoOnline { EchoOnline.shared }

    // MARK: Setting

    private var enabledKey: String? {
        online.session.map { "echoOnline.accountPlaylists.enabled.\($0.userID.uuidString.lowercased())" }
    }

    private func loadEnabled() {
        isEnabled = enabledKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false
    }

    /// Turns syncing on (everything goes up and comes down) or off (the playlists stay
    /// here as ordinary playlists; the account keeps its copy).
    func setEnabled(_ on: Bool) {
        guard let key = enabledKey else { return }
        UserDefaults.standard.set(on, forKey: key)
        isEnabled = on
        if on {
            prompted = []
            Task { await sync() }
        } else {
            unlinkAll()
        }
    }

    func signedOut() {
        unlinkAll()
        isEnabled = false
        lastSync = nil
        lastError = nil
    }

    /// Every playlist becomes an ordinary one again; nothing on the account changes.
    private func unlinkAll() {
        for i in library.playlists.indices where library.playlists[i].accountID != nil || library.playlists[i].accountTracks != nil {
            library.playlists[i].accountID = nil
            library.playlists[i].accountTracks = nil
        }
        bases = [:]
        issues = [:]
        conflicts = [:]
        prompt = nil
        requested = []
    }

    // MARK: Memory of the last sync

    /// What a linked playlist had at the last sync: its songs (keys, in order), which of
    /// them were on this device, its name, and songs downloaded for a track under another name.
    private struct Base: Codable {
        var keys: [String]
        var present: [String]
        var name: String
        var aliases: [String: UUID] = [:]
    }

    private static let basesKey = "echoOnline.accountPlaylists.bases"
    private static let excludedKey = "echoOnline.accountPlaylists.excluded"

    @ObservationIgnored private var basesCache: [UUID: Base]?

    /// Kept in memory; written to disk on every change.
    private var bases: [UUID: Base] {
        get {
            if let basesCache { return basesCache }
            let data = UserDefaults.standard.data(forKey: Self.basesKey)
            let loaded = data.flatMap { try? JSONDecoder().decode([UUID: Base].self, from: $0) } ?? [:]
            basesCache = loaded
            return loaded
        }
        set {
            basesCache = newValue
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.basesKey)
        }
    }

    /// Playlists the user keeps on this device only.
    private var excluded: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? []).compactMap(UUID.init(uuidString:))) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: Self.excludedKey) }
    }

    // MARK: Running

    /// From Echo Online's loop: syncs when the playlists changed, else every two minutes.
    func syncIfNeeded() async {
        guard isEnabled, online.isSignedIn else { return }
        if fingerprint() != lastFingerprint || Date().timeIntervalSince(lastRun) > 120 { await sync() }
    }

    /// A cheap summary of the playlists, to notice a change without syncing every ten seconds.
    private func fingerprint() -> String {
        library.playlists.map { playlist in
            "\(playlist.id)|\(playlist.name)|\(playlist.accountID?.uuidString ?? "-")|\(playlist.songIDs.count)|\(playlist.songIDs.last?.uuidString ?? "")|\(playlist.accountTracks?.count ?? -1)"
        }.joined(separator: ";") + "|\(library.contentRevision)"
    }

    func sync() async {
        loadEnabled()
        guard isEnabled, online.isSignedIn, !running else { return }
        running = true
        isSyncing = true
        defer {
            running = false
            isSyncing = false
            lastRun = Date()
            lastFingerprint = fingerprint()
        }
        let remote: [AccountPlaylistRow]
        do {
            remote = try await online.get("account_playlists?select=id,name,tracks,device,deleted,updated_at&order=created_at.asc")
        } catch {
            lastError = EchoOnline.describe(error)
            return
        }
        lastError = nil
        let resolver = currentResolver()
        var rows = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. Playlists deleted here: deleted on the account too. When every synced playlist is
        // gone at once (playlists that could not be read, a restored backup) nothing is deleted:
        // the account's playlists come back here instead.
        var memory = bases
        let gone = memory.keys.filter { id in !library.playlists.contains { $0.accountID == id } }
        let suspicious = gone.count >= 3 && gone.count == memory.count
        for accountID in gone {
            memory[accountID] = nil
            if !suspicious, rows[accountID]?.deleted == false {
                await markDeleted(accountID)
                rows[accountID]?.deleted = true
            }
        }
        bases = memory

        // 2. Linked playlists: merged with the account's copy.
        for playlist in library.playlists where playlist.accountID != nil && isEligible(playlist) {
            guard let accountID = playlist.accountID else { continue }
            if let row = rows[accountID], !row.deleted {
                await update(playlist, with: row, resolver: resolver)
            } else if let row = rows[accountID], row.deleted {
                // Deleted on another device: gone here too, unless it changed here since.
                if localKeys(of: playlist, resolver: resolver).keys == bases[accountID]?.keys {
                    library.deletePlaylist(playlist)
                } else {
                    unlink(playlist.id)
                }
                bases[accountID] = nil
            } else {
                // Missing without a trace (a reset server): it goes up again below.
                unlink(playlist.id)
                bases[accountID] = nil
            }
        }

        // 3. Playlists not on the account yet: linked, uploaded or asked about.
        let skip = excluded
        for playlist in library.playlists where playlist.accountID == nil && isEligible(playlist) {
            if skip.contains(playlist.id) {
                issues[playlist.id] = .excluded
                continue
            }
            let linked = Set(library.playlists.compactMap(\.accountID))
            let name = Self.normalized(playlist.displayName())
            let candidates = rows.values.filter { !$0.deleted && !linked.contains($0.id) && Self.normalized($0.name) == name }
                .sorted { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }
            let songs = library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
            let keys = Set(songs.map(\.onlineKey))
            if let same = candidates.first(where: { Set($0.tracks.map(\.key)) == keys || $0.tracks.isEmpty && keys.isEmpty }) {
                // The same playlist from another device: linked, not uploaded twice.
                link(playlist.id, to: same, resolver: resolver)
                clearIssue(playlist.id)
            } else if let other = candidates.first {
                let remoteKeys = Set(other.tracks.map(\.key))
                let conflict = Conflict(id: playlist.id, remoteID: other.id, name: playlist.displayName(),
                                        localCount: songs.count, remoteCount: other.tracks.count,
                                        onlyHere: keys.subtracting(remoteKeys).count, onlyOnline: remoteKeys.subtracting(keys).count,
                                        remoteDevice: other.device)
                conflicts[playlist.id] = conflict
                issues[playlist.id] = .conflict(remote: other.id)
            } else {
                await upload(playlist, songs: songs, resolver: resolver)
            }
        }

        // 4. Playlists of the account this device does not have yet.
        let linked = Set(library.playlists.compactMap(\.accountID))
        let waiting = Set(conflicts.values.map(\.remoteID))
        for row in remote where !row.deleted && !linked.contains(row.id) && !waiting.contains(row.id) {
            // An excluded playlist here keeps the account's one with the same name away.
            let name = Self.normalized(row.name)
            if library.playlists.contains(where: { skip.contains($0.id) && Self.normalized($0.displayName()) == name }) { continue }
            var playlist = library.createPlaylist(name: row.name)
            playlist.accountID = row.id
            playlist.accountTracks = row.tracks
            let resolved = resolve(row.tracks, aliases: [:], resolver: resolver)
            playlist.songIDs = resolved.ids
            if let i = library.playlists.firstIndex(where: { $0.id == playlist.id }) { library.playlists[i] = playlist }
            bases[row.id] = Base(keys: row.tracks.map(\.key), present: resolved.presentKeys, name: row.name)
        }

        // Issues of playlists that no longer exist or no longer sync.
        let current = Set(library.playlists.filter(isEligible).map(\.id))
        issues = issues.filter { current.contains($0.key) }
        conflicts = conflicts.filter { current.contains($0.key) && issues[$0.key] == .conflict(remote: $0.value.remoteID) }
        lastSync = Date()
        askAboutNextConflict()
    }

    /// Smart playlists follow their rules and playlists shared with friends have their own sync.
    func isEligible(_ playlist: Playlist) -> Bool {
        playlist.smartDefinition == nil && playlist.onlineID == nil
    }

    // MARK: Linked playlists

    private func update(_ playlist: Playlist, with row: AccountPlaylistRow, resolver: AccountTrackResolver) async {
        guard let accountID = playlist.accountID else { return }
        let base = bases[accountID] ?? Base(keys: row.tracks.map(\.key), present: [], name: row.name)
        let local = localKeys(of: playlist, resolver: resolver)
        let remoteKeys = row.tracks.map(\.key)

        var result: [OnlineTrack]
        if local.keys == base.keys {
            result = row.tracks
        } else if remoteKeys == base.keys {
            result = local.tracks
        } else {
            // Both changed: the account's order, without what was removed here, plus what was added here.
            let baseSet = Set(base.keys)
            let removedHere = baseSet.subtracting(local.keys)
            result = row.tracks.filter { !removedHere.contains($0.key) }
            result += local.tracks.filter { !baseSet.contains($0.key) }
        }
        var seen = Set<String>()
        result = result.filter { seen.insert($0.key).inserted }

        let localName = playlist.displayName()
        let name = localName != base.name ? localName : row.name
        if result.map(\.key) != remoteKeys || name != row.name {
            do {
                try await online.send("/rest/v1/account_playlists?id=eq.\(accountID.uuidString.lowercased())", method: "PATCH",
                                      body: Self.body(name: name, tracks: result), prefer: "return=minimal")
            } catch {
                issues[playlist.id] = .failed(EchoOnline.describe(error))
                return
            }
        }
        clearIssue(playlist.id)
        apply(result, name: name, to: playlist.id, accountID: accountID, aliases: local.aliases, resolver: resolver)
    }

    /// The playlist as this device has it: its songs in their order, with the songs it has
    /// not downloaded kept where they were. A song removed here is left out.
    private func localKeys(of playlist: Playlist, resolver: AccountTrackResolver)
        -> (keys: [String], tracks: [OnlineTrack], aliases: [String: UUID]) {
        let accountID = playlist.accountID
        let base = accountID.flatMap { bases[$0] }
        let present = Set(base?.present ?? [])
        var aliases = base?.aliases ?? [:]
        let inPlaylist = Set(playlist.songIDs)
        let tracks = playlist.accountTracks ?? []

        // Songs downloaded for a track arrive under their own title: they stand for that track.
        let representedIDs = Set(tracks.compactMap { track in aliases[track.key] ?? resolver.song(for: track)?.id })
        let newcomers = playlist.songIDs.filter { !representedIDs.contains($0) }.compactMap(library.song(withID:))
        for track in tracks where aliases[track.key] == nil && resolver.song(for: track) == nil && requested.contains(track.key) {
            let loose = EchoOnline.looseKey(title: track.title, artist: track.artist)
            if let song = newcomers.first(where: {
                let other = EchoOnline.looseKey(title: $0.title, artist: $0.artist)
                return EchoOnline.sameTrack(loose, other) || (other.artist == loose.artist && (other.title.contains(loose.title) || loose.title.contains(other.title)))
            }) {
                aliases[track.key] = song.id
            }
        }

        // Tracks tied to a song in the playlist follow the playlist's order; the others float
        // after the track they came after.
        var bySong: [UUID: OnlineTrack] = [:]
        var floating: [(track: OnlineTrack, after: String?)] = []
        /// Songs downloaded since the last sync: they keep the place of their track.
        var arrived = Set<UUID>()
        var previous: String?
        for track in tracks {
            let song = aliases[track.key].flatMap(library.song(withID:)) ?? resolver.song(for: track)
            if let song, inPlaylist.contains(song.id) {
                if base != nil, !present.contains(track.key) {
                    arrived.insert(song.id)
                    floating.append((track, previous))
                } else if bySong[song.id] == nil {
                    bySong[song.id] = track
                }
            } else if song != nil, present.contains(track.key) {
                // It was here at the last sync and is not in the playlist now: removed here.
            } else {
                floating.append((track, previous))
            }
            previous = track.key
        }
        var result: [OnlineTrack] = []
        var emitted = Set<String>()
        func emit(_ track: OnlineTrack) {
            guard emitted.insert(track.key).inserted else { return }
            result.append(track)
            for item in floating where item.after == track.key { emit(item.track) }
        }
        for item in floating where item.after == nil { emit(item.track) }
        for id in playlist.songIDs where !arrived.contains(id) {
            if let track = bySong[id] {
                emit(track)
            } else if let song = library.song(withID: id), song.podcastEpisodeID == nil {
                emit(OnlineTrack(song))
            }
        }
        for item in floating where !emitted.contains(item.track.key) { emit(item.track) }
        return (result.map(\.key), result, aliases)
    }

    /// The playlist here becomes `tracks`: the songs this device has, in order, and the rest to download.
    private func apply(_ tracks: [OnlineTrack], name: String, to playlistID: UUID, accountID: UUID,
                       aliases: [String: UUID], resolver: AccountTrackResolver) {
        let keys = Set(tracks.map(\.key))
        let aliases = aliases.filter { keys.contains($0.key) && library.song(withID: $0.value) != nil }
        let resolved = resolve(tracks, aliases: aliases, resolver: resolver)
        if let i = library.playlists.firstIndex(where: { $0.id == playlistID }) {
            var playlist = library.playlists[i]
            playlist.songIDs = resolved.ids
            playlist.accountTracks = tracks
            playlist.accountID = accountID
            if playlist.displayName() != name {
                playlist.name = name
                playlist.automaticNameKey = nil
            }
            // One write, and only when something changed.
            let old = library.playlists[i]
            if old.songIDs != playlist.songIDs || old.accountTracks != playlist.accountTracks || old.name != playlist.name
                || old.accountID != playlist.accountID || old.automaticNameKey != playlist.automaticNameKey {
                library.playlists[i] = playlist
            }
        }
        bases[accountID] = Base(keys: tracks.map(\.key), present: resolved.presentKeys, name: name, aliases: aliases)
    }

    private func resolve(_ tracks: [OnlineTrack], aliases: [String: UUID], resolver: AccountTrackResolver)
        -> (ids: [UUID], presentKeys: [String]) {
        var ids: [UUID] = []
        var seen = Set<UUID>()
        var present: [String] = []
        for track in tracks {
            guard let song = aliases[track.key].flatMap(library.song(withID:)) ?? resolver.song(for: track) else { continue }
            present.append(track.key)
            if seen.insert(song.id).inserted { ids.append(song.id) }
        }
        return (ids, present)
    }

    private func link(_ playlistID: UUID, to row: AccountPlaylistRow, resolver: AccountTrackResolver) {
        guard let i = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        library.playlists[i].accountID = row.id
        library.playlists[i].accountTracks = row.tracks
        bases[row.id] = Base(keys: row.tracks.map(\.key), present: [], name: library.playlists[i].displayName())
        // From the account's copy: its order and the songs this device lacks.
        apply(row.tracks, name: library.playlists[i].displayName(), to: playlistID, accountID: row.id, aliases: [:], resolver: resolver)
    }

    private func unlink(_ playlistID: UUID) {
        guard let i = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        library.playlists[i].accountID = nil
        library.playlists[i].accountTracks = nil
    }

    private func upload(_ playlist: Playlist, songs: [Song], resolver: AccountTrackResolver) async {
        var seen = Set<String>()
        let tracks = songs.map { OnlineTrack($0) }.filter { seen.insert($0.key).inserted }
        do {
            let data = try await online.send("/rest/v1/account_playlists", method: "POST",
                                             body: Self.body(name: playlist.displayName(), tracks: tracks), prefer: "return=representation")
            guard let row = try OnlineJSON.decoder.decode([AccountPlaylistRow].self, from: data).first else {
                throw OnlineError.server(OL("online_account_playlists_error"))
            }
            clearIssue(playlist.id)
            apply(tracks, name: playlist.displayName(), to: playlist.id, accountID: row.id, aliases: [:], resolver: resolver)
        } catch {
            issues[playlist.id] = .failed(EchoOnline.describe(error))
        }
    }

    private func markDeleted(_ accountID: UUID) async {
        var body = Self.body(name: nil, tracks: [])
        body["deleted"] = true
        _ = try? await online.send("/rest/v1/account_playlists?id=eq.\(accountID.uuidString.lowercased())", method: "PATCH",
                                   body: body, prefer: "return=minimal")
    }

    private static func body(name: String?, tracks: [OnlineTrack]) -> [String: Any] {
        var body: [String: Any] = [
            "tracks": tracks.prefix(5000).map { track -> [String: Any] in
                var plain = track
                plain.streamURL = nil
                plain.coverURL = nil
                return plain.json
            },
            "device": String(UIDevice.current.name.prefix(80)),
            "updated_at": OnlineJSON.string(Date()),
        ]
        if let name { body["name"] = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)).nonEmpty ?? "Playlist" }
        return body
    }

    /// "Chill  Vibes" and "chill vibes" are the same playlist name.
    static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func clearIssue(_ playlistID: UUID) {
        if issues[playlistID] != nil { issues[playlistID] = nil }
        if conflicts[playlistID] != nil { conflicts[playlistID] = nil }
    }

    // MARK: Conflicts

    private func askAboutNextConflict() {
        guard prompt == nil, let next = conflicts.values.sorted(by: { $0.name < $1.name }).first(where: { !prompted.contains($0.id) }) else { return }
        prompted.insert(next.id)
        if UIApplication.shared.applicationState == .active {
            prompt = next
        } else {
            notify(next)
        }
    }

    private func notify(_ conflict: Conflict) {
        let content = UNMutableNotificationContent()
        content.title = OL("online_account_conflict_title")
        content.body = OL("online_account_conflict_notification", conflict.name)
        content.threadIdentifier = "echo-online-playlists"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "echo-account-conflict-\(conflict.id)", content: content, trigger: nil))
    }

    /// Shows the choices for a playlist again (its warning's "Try again").
    func retry(_ playlistID: UUID) {
        if let conflict = conflicts[playlistID] {
            prompt = conflict
            return
        }
        // Excluded or failed: back in the sync, which asks again if it still conflicts.
        var skip = excluded
        if skip.remove(playlistID) != nil { excluded = skip }
        issues[playlistID] = nil
        prompted.remove(playlistID)
        Task {
            await sync()
            if let conflict = conflicts[playlistID] { prompt = conflict }
        }
    }

    /// Both become one playlist with every song of either, none twice.
    func merge(_ conflict: Conflict) async {
        prompt = nil
        guard let playlist = library.playlists.first(where: { $0.id == conflict.id }) else { return }
        do {
            let rows: [AccountPlaylistRow] = try await online.get("account_playlists?id=eq.\(conflict.remoteID.uuidString.lowercased())&select=id,name,tracks,device,deleted,updated_at")
            guard let row = rows.first, !row.deleted else { await sync(); return }
            var seen = Set<String>()
            var tracks = row.tracks.filter { seen.insert($0.key).inserted }
            for song in library.songs(in: playlist) where song.podcastEpisodeID == nil {
                let track = OnlineTrack(song)
                if seen.insert(track.key).inserted { tracks.append(track) }
            }
            try await online.send("/rest/v1/account_playlists?id=eq.\(row.id.uuidString.lowercased())", method: "PATCH",
                                  body: Self.body(name: row.name, tracks: tracks), prefer: "return=minimal")
            clearIssue(conflict.id)
            apply(tracks, name: playlist.displayName(), to: playlist.id, accountID: row.id, aliases: [:],
                  resolver: currentResolver())
        } catch {
            issues[conflict.id] = .failed(EchoOnline.describe(error))
        }
        await sync()
    }

    /// This playlist goes up as its own playlist; the account's one comes here beside it.
    func keepBoth(_ conflict: Conflict) async {
        prompt = nil
        guard let playlist = library.playlists.first(where: { $0.id == conflict.id }) else { return }
        clearIssue(conflict.id)
        let songs = library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
        await upload(playlist, songs: songs, resolver: currentResolver())
        await sync()
    }

    /// This playlist stays on this device only, with a warning until the user tries again.
    func keepHere(_ conflict: Conflict) {
        prompt = nil
        var skip = excluded
        skip.insert(conflict.id)
        excluded = skip
        conflicts[conflict.id] = nil
        issues[conflict.id] = .excluded
    }

    /// Asked again later: the warning stays on the playlist.
    func decideLater() {
        prompt = nil
        askAboutNextConflict()
    }

    // MARK: Songs this device does not have

    /// The account's songs of this playlist that are not on this device.
    func missingTracks(in playlist: Playlist) -> [OnlineTrack] {
        guard isEnabled, playlist.accountID != nil, let tracks = playlist.accountTracks, !tracks.isEmpty else { return [] }
        let aliases = playlist.accountID.flatMap { bases[$0] }?.aliases ?? [:]
        let resolver = currentResolver()
        // A song the library has (also one downloaded since the last sync) is not missing.
        return tracks.filter { track in
            if let id = aliases[track.key], library.song(withID: id) != nil { return false }
            return resolver.song(for: track) == nil
        }
    }

    @ObservationIgnored private var resolverCache: (revision: UInt64, resolver: AccountTrackResolver)?

    /// The library's songs by name, rebuilt only when the library changed.
    private func currentResolver() -> AccountTrackResolver {
        if let cached = resolverCache, cached.revision == library.contentRevision { return cached.resolver }
        let resolver = AccountTrackResolver(songs: library.songs)
        resolverCache = (library.contentRevision, resolver)
        return resolver
    }

    func isRequested(_ track: OnlineTrack) -> Bool { requested.contains(track.key) }

    /// Downloads songs of the playlist; they land in it, in their place, once downloaded.
    func download(_ tracks: [OnlineTrack], into playlist: Playlist, ask: ((MornyeDownloadRequest) -> Void)?) {
        let fresh = tracks.filter { !requested.contains($0.key) }
        guard !fresh.isEmpty else { return }
        requested.formUnion(fresh.map(\.key))
        let playlistID = playlist.id
        let title = playlist.displayName()
        FetchDownloadChoice.gate(title: title, subtitle: nil, coverURL: fresh.first?.artworkURL, count: fresh.count, ask: ask) {
            var matched: [OnlineMusicTrack] = []
            for track in fresh {
                if let match = await EchoShareReceiver.match(EchoShareTrack(title: track.title, artist: track.artist,
                                                                           album: track.album, duration: track.duration)) {
                    matched.append(match)
                } else {
                    AccountPlaylistSync.shared.requested.remove(track.key)
                }
            }
            // The download queue takes one batch at a time: a quick second tap waits its turn.
            while CatalogDownloads.shared.busy { try? await Task.sleep(for: .milliseconds(250)) }
            let result = await CatalogDownloads.shared.enqueue(matched, playlistID: playlistID)
            if result.queued + result.existing == 0 {
                for track in fresh { AccountPlaylistSync.shared.requested.remove(track.key) }
            }
        }
    }

    /// Takes a song this device does not have out of the playlist, on every device.
    func remove(_ track: OnlineTrack, from playlist: Playlist) {
        guard let i = library.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        library.playlists[i].accountTracks?.removeAll { $0.key == track.key }
        Task { await sync() }
    }
}

// MARK: - Rows and matching

struct AccountPlaylistRow: Decodable, Sendable {
    let id: UUID
    var name: String
    var tracks: [OnlineTrack]
    var device: String
    var deleted: Bool
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey { case id, name, tracks, device, deleted, updatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        // A song the account cannot read is skipped, not the whole playlist.
        tracks = (try? c.decode([AccountLossyTrack].self, forKey: .tracks))?.compactMap(\.track) ?? []
        device = (try? c.decodeIfPresent(String.self, forKey: .device)) ?? ""
        // Before the "deleted" column was added (Documentation/EchoOnline.sql), nothing is deleted.
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? false
        updatedAt = try? c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

private struct AccountLossyTrack: Decodable {
    let track: OnlineTrack?
    init(from decoder: Decoder) throws { track = try? OnlineTrack(from: decoder) }
}

/// Finds the song in the library a track of the account stands for: the same title and
/// artist, or the same song under a slightly different name ("(Official Video)", "feat. …").
struct AccountTrackResolver {
    private var exact: [String: Song] = [:]
    private var loose: [String: [(key: (title: String, artist: String), song: Song)]] = [:]

    init(songs: [Song]) {
        for song in songs where song.podcastEpisodeID == nil {
            if exact[song.onlineKey] == nil { exact[song.onlineKey] = song }
            let key = EchoOnline.looseKey(title: song.title, artist: song.artist)
            loose[Self.bucket(key.title), default: []].append((key, song))
        }
    }

    func song(for track: OnlineTrack) -> Song? {
        if let song = exact[track.key] { return song }
        let key = EchoOnline.looseKey(title: track.title, artist: track.artist)
        return loose[Self.bucket(key.title)]?.first { EchoOnline.sameTrack($0.key, key) }?.song
    }

    private static func bucket(_ title: String) -> String {
        String(title.split(separator: " ").first ?? "")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
