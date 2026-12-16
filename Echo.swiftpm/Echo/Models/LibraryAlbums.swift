import Foundation

struct AlbumGroup: Identifiable, Sendable {
    /// Normalized once: lists, lookups and zoom transitions read it for every row.
    let id: String
    let name: String
    let artist: String
    let songs: [Song]

    init(name: String, artist: String, songs: [Song]) {
        self.init(id: LibraryAlbumDestination(name: name, artist: artist).identity, name: name, artist: artist, songs: songs)
    }

    init(id: String, name: String, artist: String, songs: [Song]) {
        self.id = id
        self.name = name
        self.artist = artist
        self.songs = songs
    }

    /// The same album with up-to-date copies of its songs (for example new play dates).
    func replacingSongs(_ songs: [Song]) -> AlbumGroup {
        AlbumGroup(id: id, name: name, artist: artist, songs: songs)
    }
}

enum LibraryAlbums {
    static func contains(_ song: Song, in album: LibraryAlbumDestination) -> Bool {
        destinations(for: song).contains { $0.identity == album.identity }
    }

    /// Reuses library identities and leaves file tags, artist credits and playlist links intact.
    @discardableResult
    static func add(_ songIDs: [UUID], to album: LibraryAlbumDestination, songs: inout [Song]) -> Int {
        guard !album.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }
        let requested = Set(songIDs)
        let members = songs.filter { contains($0, in: album) }
        var memberIDs = Set(members.map(\.id))
        var recordings = Set(members.map { LibrarySongMatchIndex.Key(title: $0.title, artist: $0.artist) })
        var added = 0
        for index in songs.indices where requested.contains(songs[index].id) {
            let song = songs[index]
            let recording = LibrarySongMatchIndex.Key(title: song.title, artist: song.artist)
            guard song.podcastEpisodeID == nil, !memberIDs.contains(song.id), !recordings.contains(recording) else { continue }
            songs[index].additionalAlbums = LibraryAlbumDestination.unique((song.additionalAlbums ?? []) + [album])
            memberIDs.insert(song.id)
            recordings.insert(recording)
            added += 1
        }
        return added
    }

    private static func destinations(for song: Song) -> [LibraryAlbumDestination] {
        guard song.podcastEpisodeID == nil else { return [] }
        let original = song.album.map { LibraryAlbumDestination(name: $0, artist: song.artist) }
        return LibraryAlbumDestination.unique([original].compactMap { $0 } + (song.additionalAlbums ?? []))
    }

    static func groups(from songs: [Song]) -> [AlbumGroup] {
        // Reference buckets, and every name normalized once per distinct value: the
        // same artists and albums repeat across thousands of songs.
        final class Group {
            let destination: LibraryAlbumDestination
            let identity: String
            var tracks: [Song] = []
            var songIDs: Set<UUID> = []
            var recordings: Set<LibrarySongMatchIndex.Key> = []
            init(destination: LibraryAlbumDestination, identity: String) {
                self.destination = destination
                self.identity = identity
            }
        }
        var albums: [String: Group] = [:]
        var identities: [LibraryAlbumDestination: String] = [:]
        var normalizedArtists: [String: String] = [:]
        func identity(_ destination: LibraryAlbumDestination) -> String {
            if let known = identities[destination] { return known }
            let value = destination.identity
            identities[destination] = value
            return value
        }
        for song in songs where song.podcastEpisodeID == nil {
            // The same albums as `destinations(for:)`, in the same order.
            var candidates = (song.additionalAlbums ?? [])
            if let album = song.album { candidates.insert(LibraryAlbumDestination(name: album, artist: song.artist), at: 0) }
            var seen: Set<String> = []
            var recording: LibrarySongMatchIndex.Key?
            for destination in candidates where !destination.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let id = identity(destination)
                guard seen.insert(id).inserted else { continue }
                let key: LibrarySongMatchIndex.Key
                if let recording { key = recording } else {
                    let artist = normalizedArtists[song.artist] ?? LibrarySongMatchIndex.Key.normalize(song.artist)
                    normalizedArtists[song.artist] = artist
                    key = LibrarySongMatchIndex.Key(normalizedTitle: LibrarySongMatchIndex.Key.normalize(song.title), normalizedArtist: artist)
                    recording = key
                }
                let group: Group
                if let existing = albums[id] { group = existing } else {
                    group = Group(destination: destination, identity: id)
                    albums[id] = group
                }
                guard !group.songIDs.contains(song.id), !group.recordings.contains(key) else { continue }
                group.tracks.append(song)
                group.songIDs.insert(song.id)
                group.recordings.insert(key)
            }
        }
        return albums.values.map { AlbumGroup(id: $0.identity, name: $0.destination.name, artist: $0.destination.artist, songs: $0.tracks) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
