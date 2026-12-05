import SwiftUI

/// What you pick in Bridge, and the transfer that follows.
@Observable
@MainActor
final class BridgeModel {
    enum Tab: String, CaseIterable, Identifiable {
        case songs, albums, artists, playlists, favorites
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .songs: "bridge_tab_songs"
            case .albums: "bridge_tab_albums"
            case .artists: "bridge_tab_artists"
            case .playlists: "bridge_tab_playlists"
            case .favorites: "bridge_tab_favorites"
            }
        }

        var symbol: String {
            switch self {
            case .songs: "music.note"
            case .albums: "square.stack"
            case .artists: "music.mic"
            case .playlists: "music.note.list"
            case .favorites: "heart.fill"
            }
        }
    }

    enum Phase: Equatable {
        case review
        case working(message: String, fraction: Double?)
        case finished
        case failed(String)
    }

    var tab: Tab = .songs
    var query = ""
    var selectedSongs = Set<UUID>()
    var selectedPlaylists = Set<UUID>()

    // Library snapshot, rebuilt when the library changes.
    private(set) var songs: [Song] = []
    private(set) var albums: [AlbumGroup] = []
    private(set) var artists: [ArtistGroup] = []
    private(set) var playlists: [Playlist] = []
    private(set) var playlistSongIDs: [UUID: [UUID]] = [:]
    private(set) var favoriteIDs = Set<UUID>()

    var showingTransfer = false
    var phase: Phase = .review
    var result = BridgeTransferResult()
    private var transferTask: Task<Void, Never>?

    var useAppleCovers: Bool {
        get { access(keyPath: \.useAppleCovers); return UserDefaults.standard.object(forKey: "bridgeAppleCovers") as? Bool ?? true }
        set { withMutation(keyPath: \.useAppleCovers) { UserDefaults.standard.set(newValue, forKey: "bridgeAppleCovers") } }
    }

    var includeFavorites: Bool {
        get { access(keyPath: \.includeFavorites); return UserDefaults.standard.object(forKey: "bridgeFavorites") as? Bool ?? true }
        set { withMutation(keyPath: \.includeFavorites) { UserDefaults.standard.set(newValue, forKey: "bridgeFavorites") } }
    }

    func reload(from library: MusicLibraryManager) {
        songs = BridgeLibraryExport.songs(in: library)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        albums = LibraryAlbums.groups(from: songs)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        artists = ArtistCredits.groups(for: songs, unknownName: bridgeText("bridge_unknown_artist"))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        playlists = library.playlists
        playlistSongIDs = Dictionary(uniqueKeysWithValues: playlists.map { playlist in
            (playlist.id, library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }.map(\.id))
        })
        favoriteIDs = Set(library.favoriteSongIDs)
        let known = Set(songs.map(\.id))
        selectedSongs.formIntersection(known)
        selectedPlaylists.formIntersection(Set(playlists.map(\.id)))
    }

    // MARK: - Filtering

    private func matches(_ text: String...) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return text.contains { $0.localizedStandardContains(query) }
    }

    var visibleSongs: [Song] { songs.filter { matches($0.title, $0.artist, $0.album ?? "") } }
    var visibleFavorites: [Song] { songs.filter { favoriteIDs.contains($0.id) && matches($0.title, $0.artist, $0.album ?? "") } }
    var visibleAlbums: [AlbumGroup] { albums.filter { matches($0.name, $0.artist) } }
    var visibleArtists: [ArtistGroup] { artists.filter { matches($0.name) } }
    var visiblePlaylists: [Playlist] { playlists.filter { matches($0.displayName()) } }

    // MARK: - Group selection
    // Albums and artists are picked through their songs: a group shows as
    // selected when all its songs are, and picking it picks all of them.

    func isSelected(_ songIDs: [UUID]) -> Bool {
        !songIDs.isEmpty && songIDs.allSatisfy(selectedSongs.contains)
    }

    func isPartlySelected(_ songIDs: [UUID]) -> Bool {
        songIDs.contains(where: selectedSongs.contains) && !isSelected(songIDs)
    }

    func groupSelection<Group: Identifiable>(_ groups: [Group], songs: @escaping (Group) -> [UUID]) -> Binding<Set<Group.ID>> {
        Binding(
            get: { Set(groups.filter { self.isSelected(songs($0)) }.map(\.id)) },
            set: { newValue in
                for group in groups {
                    let ids = songs(group)
                    let wasSelected = self.isSelected(ids)
                    let isSelected = newValue.contains(group.id)
                    if isSelected && !wasSelected { self.selectedSongs.formUnion(ids) }
                    if !isSelected && wasSelected { self.selectedSongs.subtract(ids) }
                }
            }
        )
    }

    /// Selects everything shown in the current tab, or clears it when all of it is selected.
    func toggleAllVisible() {
        switch tab {
        case .songs: toggle(visibleSongs.map(\.id))
        case .favorites: toggle(visibleFavorites.map(\.id))
        case .albums: toggle(visibleAlbums.flatMap { $0.songs.map(\.id) })
        case .artists: toggle(visibleArtists.flatMap { $0.songs.map(\.id) })
        case .playlists:
            let ids = Set(visiblePlaylists.map(\.id))
            if ids.isSubset(of: selectedPlaylists) { selectedPlaylists.subtract(ids) } else { selectedPlaylists.formUnion(ids) }
        }
    }

    var allVisibleSelected: Bool {
        switch tab {
        case .songs: isSelected(visibleSongs.map(\.id))
        case .favorites: isSelected(visibleFavorites.map(\.id))
        case .albums: isSelected(visibleAlbums.flatMap { $0.songs.map(\.id) })
        case .artists: isSelected(visibleArtists.flatMap { $0.songs.map(\.id) })
        case .playlists: !visiblePlaylists.isEmpty && Set(visiblePlaylists.map(\.id)).isSubset(of: selectedPlaylists)
        }
    }

    private func toggle(_ ids: [UUID]) {
        if isSelected(ids) { selectedSongs.subtract(ids) } else { selectedSongs.formUnion(ids) }
    }

    func clearSelection() {
        selectedSongs.removeAll()
        selectedPlaylists.removeAll()
    }

    // MARK: - Summary

    /// Every song that will be transferred: picked songs plus the songs of picked playlists.
    var transferSongIDs: Set<UUID> {
        selectedPlaylists.reduce(into: selectedSongs) { result, id in
            result.formUnion(playlistSongIDs[id] ?? [])
        }
    }

    var transferFavoriteCount: Int { includeFavorites ? transferSongIDs.intersection(favoriteIDs).count : 0 }
    var hasSelection: Bool { !transferSongIDs.isEmpty }

    // MARK: - Transfer

    func start(library: MusicLibraryManager) {
        guard transferTask == nil else { return }
        phase = .working(message: bridgeText("bridge_step_starting"), fraction: nil)
        let selection = BridgeLibraryExport.Selection(songIDs: selectedSongs, playlistIDs: selectedPlaylists, includeFavorites: includeFavorites)
        let useAppleCovers = useAppleCovers
        transferTask = Task {
            defer { transferTask = nil }
            let report: @Sendable (String, Double?) -> Void = { message, fraction in
                Task { @MainActor in
                    // Ignore progress that arrives after the run ended.
                    guard case .working = self.phase else { return }
                    self.phase = .working(message: message, fraction: fraction)
                }
            }
            let plan = await BridgeLibraryExport.plan(for: selection, library: library, useAppleCovers: useAppleCovers) { message, fraction in
                report(message, fraction.map { $0 * 0.4 })
            }
            do {
                result = try await BridgeDevice.shared.transfer(plan) { message, fraction in
                    report(message, fraction.map { 0.4 + $0 * 0.6 })
                }
                phase = .finished
                clearSelection()
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    var isWorking: Bool { transferTask != nil }
}
