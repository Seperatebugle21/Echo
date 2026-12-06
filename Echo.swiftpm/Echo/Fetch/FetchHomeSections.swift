import SwiftUI

// ============================================================
// MARK: - Fetch home: things to download
// ============================================================
//
// Ideas taken from the library: artists to find more of, albums with only
// a few songs, and Spotify playlists when Spotify is connected.

/// A titled row that scrolls sideways.
struct FetchShelf<Content: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.bold())
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    content
                }
                .padding(.horizontal)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}


// MARK: - Artists

/// The artists listened to most lately, to find more of their songs.
struct FetchArtistShelf: View {
    @State private var library = MusicLibraryManager.shared

    private var artists: [ArtistGroup] {
        let groups = library.artistGroups.filter { !$0.name.isEmpty && !$0.songs.isEmpty }
        func recency(_ group: ArtistGroup) -> Date {
            group.songs.map { $0.lastPlayed ?? $0.dateAdded }.max() ?? .distantPast
        }
        return Array(groups.sorted { recency($0) > recency($1) }.prefix(12))
    }

    var body: some View {
        let artists = artists
        if !artists.isEmpty {
            FetchShelf(title: "fetch_home_artists", detail: "fetch_home_artists_detail") {
                ForEach(artists) { artist in
                    NavigationLink {
                        ArtistCompletionView(name: artist.name)
                    } label: {
                        VStack(spacing: 8) {
                            ArtistArtworkView(songs: artist.songs)
                                .frame(width: 96, height: 96)
                                .clipShape(Circle())
                                .overlay { Circle().stroke(Color.primary.opacity(0.07), lineWidth: 1) }
                            Text(artist.name)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .frame(width: 100)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HomePressStyle())
                }
            }
        }
    }
}


// MARK: - Albums

/// Albums in the library with only a few of their songs.
struct FetchAlbumShelf: View {
    @State private var library = MusicLibraryManager.shared
    @State private var albums: [AlbumGroup] = []

    var body: some View {
        Group {
            if !albums.isEmpty {
                FetchShelf(title: "fetch_home_albums", detail: "fetch_home_albums_detail") {
                    ForEach(albums) { album in
                        NavigationLink {
                            AlbumCompletionView(title: album.name, artist: album.artist)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                if let song = album.songs.first {
                                    SongArtworkView(song: song, cornerRadius: 16)
                                        .frame(width: 140, height: 140)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                                        }
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(album.name)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(verbatim: "\(album.artist) · \(String(format: EchoLocalization.string("fetch_collection_songs_count"), album.songs.count))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 140, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HomePressStyle())
                    }
                }
            }
        }
        .task(id: library.songs.count) { albums = Self.incomplete(in: library.songs) }
    }

    /// Albums with two to five songs, newest first; singles are left out.
    private static func incomplete(in songs: [Song]) -> [AlbumGroup] {
        func plain(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        return LibraryAlbums.groups(from: songs)
            .filter { album in
                guard !album.name.trimmingCharacters(in: .whitespaces).isEmpty,
                      (1...5).contains(album.songs.count) else { return false }
                // A single is named after its song.
                if album.songs.count == 1, let song = album.songs.first,
                   plain(album.name).hasPrefix(plain(song.title)) { return false }
                return true
            }
            .sorted { ($0.songs.map(\.dateAdded).max() ?? .distantPast) > ($1.songs.map(\.dateAdded).max() ?? .distantPast) }
            .prefix(12)
            .map { $0 }
    }
}


// MARK: - Spotify playlists

/// The playlists in the connected Spotify account.
struct FetchSpotifyShelf: View {
    @State private var spotify = SpotifyManager.shared
    @State private var playlists: [SpotifyPlaylist] = []

    var body: some View {
        Group {
            if spotify.isConnected, !playlists.isEmpty {
                FetchShelf(title: "fetch_home_playlists", detail: "fetch_home_playlists_detail") {
                    ForEach(playlists) { playlist in
                        NavigationLink {
                            SpotifyPlaylistDetailView(playlist: playlist)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                FetchCoverView(url: playlist.artworkURL, symbol: "music.note.list", size: 140, cornerRadius: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(playlist.name)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(verbatim: String(format: EchoLocalization.string("fetch_collection_songs_count"), playlist.trackCount))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 140, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HomePressStyle())
                    }
                }
            }
        }
        .task(id: spotify.isConnected) {
            guard spotify.isConnected else { playlists = []; return }
            if let loaded = try? await SpotifyAPI.shared.getPlaylists() {
                playlists = Array(loaded.prefix(20))
            }
        }
    }
}
