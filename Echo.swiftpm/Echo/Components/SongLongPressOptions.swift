import SwiftUI

/// Holding a song opens its menu, the same sheet as its "…" button.
private struct SongLongPressOptions: ViewModifier {
    let song: Song
    let enabled: Bool
    @State private var presented: Song?

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(
                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    presented = MusicLibraryManager.shared.song(withID: song.id) ?? song
                },
                including: enabled ? .all : .subviews
            )
            .accessibilityAction(named: Text("home_song_options")) {
                if enabled { presented = song }
            }
            .sheet(item: $presented) { SongOptionsView(song: $0) }
    }
}

extension View {
    func songLongPressOptions(_ song: Song, enabled: Bool = true) -> some View {
        modifier(SongLongPressOptions(song: song, enabled: enabled))
    }
}
