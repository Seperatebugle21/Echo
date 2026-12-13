import SwiftUI

/// Screens the CI screenshot run opens with `-echoPreviewScreen <name>`.
/// The launch argument lives only in the volatile argument domain, so normal launches never see it.
enum EchoPreview {
    static var screen: String? {
        guard let value = UserDefaults.standard.string(forKey: "echoPreviewScreen"), value != "none" else { return nil }
        return value
    }

    static var panel: NowPlayingPanel? {
        switch screen { case "lyrics": .lyrics; case "queue": .queue; default: nil }
    }

    static var opensPlayer: Bool { ["nowPlaying", "lyrics", "queue"].contains(screen ?? "") }

    enum Sheet: String, Identifiable { case album, playlist, artist, songs, appearance, theme; var id: String { rawValue } }
    static var sheet: Sheet? { screen.flatMap(Sheet.init(rawValue:)) }
}

/// Plays the first song and opens the player, or shows a detail page, for the screenshot run.
struct EchoPreviewModifier: ViewModifier {
    let presentation: MiniPlayerPresentation
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(MusicLibraryManager.self) private var library
    @State private var sheet: EchoPreview.Sheet?

    func body(content: Content) -> some View {
        content
            .task {
                guard EchoPreview.screen != nil else { return }
                try? await Task.sleep(for: .seconds(1.5))
                if EchoPreview.opensPlayer, let song = library.songs.first, let url = library.getURL(for: song) {
                    audioPlayer.play(song: song, url: url, queue: Array(library.songs.prefix(12)))
                    try? await Task.sleep(for: .seconds(1))
                    audioPlayer.togglePlayPause()
                    try? await Task.sleep(for: .seconds(0.6))
                    presentation.open(reduceMotion: true)
                } else {
                    sheet = EchoPreview.sheet
                }
            }
            .sheet(item: $sheet) { item in
                NavigationStack {
                    switch item {
                    case .album:
                        if let album = library.albumGroups.first { AlbumDetailView(album: album) }
                    case .playlist:
                        if let playlist = library.playlists.first { PlaylistDetailView(playlist: playlist) }
                    case .artist:
                        if let artist = library.artistGroups.first { ArtistDetailView(artist: artist) }
                    case .songs: SongsView()
                    case .appearance: AppCustomizationSettingsView()
                    case .theme: ThemeSettingsView()
                    }
                }
            }
    }
}
