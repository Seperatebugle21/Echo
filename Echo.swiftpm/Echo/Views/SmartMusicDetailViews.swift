import SwiftUI
import Charts

enum SmartMusicFormatting {
    static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.calendar?.locale = EchoLanguage.current.locale
        return formatter.string(from: max(0, seconds.isFinite ? seconds : 0)) ?? "0"
    }
    static func period(_ months: Int) -> String { EchoLocalization.string("smart_period_\(months)") }
}

struct SmartAlbumsOverview: View {
    let albums: [AlbumGroup]
    @Environment(MusicLibraryManager.self) private var library
    @State private var resolved: [AlbumGroup] = []
    var body: some View {
        List(resolved) { album in
                NavigationLink { AlbumDetailView(album: album) } label: {
                    HStack(spacing: 12) {
                        if let song = album.songs.first { SongArtworkView(song: song, cornerRadius: 10).frame(width: 52, height: 52) }
                        VStack(alignment: .leading, spacing: 3) { Text(album.name); Text(album.artist).font(.caption).foregroundStyle(.secondary) }
                    }
                }.albumFavoriteActions(FavoriteAlbum(album: album), swipe: true)
        }.echoBackground().navigationTitle("smart_revisit").navigationBarTitleDisplayMode(.inline)
            .task(id: library.contentRevision) {
                let songs = library.songs, ids = albums.map(\.id)
                resolved = await Task.detached(priority: .utility) {
                    let groups = Dictionary(uniqueKeysWithValues: LibraryAlbums.groups(from: songs).map { ($0.id, $0) })
                    return ids.compactMap { groups[$0] }
                }.value
            }
    }
}

struct SmartMusicCollectionView: View {
    let title: String
    let songIDs: [UUID]
    @Environment(MusicLibraryManager.self) private var library
    @State private var songs: [Song] = []
    @State private var selectedSong: Song?
    private let model = HomeSmartSectionsModel.shared
    var body: some View {
        List {
            if let first = songs.first {
                HStack {
                    Button("action_play_now", systemImage: "play.fill") { _ = model.play(first, queue: songs) }
                    Spacer()
                    Button("smart_shuffle", systemImage: "shuffle") {
                        let shuffled = songs.shuffled()
                        if let first = shuffled.first { _ = model.play(first, queue: shuffled) }
                    }
                }.buttonStyle(.borderless).foregroundStyle(Color.accentColor)
            }
            ForEach(songs) { song in
                Button { _ = model.play(song, queue: songs) } label: { LibrarySongRow(song: song) }
                    .buttonStyle(.plain)
                    .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in selectedSong = song })
                    .accessibilityAction(named: Text("home_song_options")) { selectedSong = song }
            }
            if songs.isEmpty { Text("smart_collection_empty").foregroundStyle(.secondary) }
        }.echoBackground().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .task(id: library.songRevision) {
                songs = songIDs.compactMap { library.song(withID: $0) }.filter {
                    HomeFileCheck.exists($0, library: library)
                }
            }
            .sheet(item: $selectedSong) { SongOptionsView(song: $0) }
    }
}
