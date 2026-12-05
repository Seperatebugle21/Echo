import Foundation

extension SourceRepositoryStore {
    /// Lets the lyrics search ask lyrics sources, after Echo's own providers.
    nonisolated static func installLyricsLookup() {
        LyricsManager.sourceLookup = { title, artist, album, duration in
            guard let track = await SourceRepositoryStore.shared.findLyrics(
                title: title, artist: artist, album: album, duration: duration > 0 ? duration : nil)
            else { return nil }
            return LyricsManager.LyricsResponse(plainLyrics: track.lyrics, syncedLyrics: track.syncedLyrics, source: .sources)
        }
    }
}
