import SwiftUI
import UIKit

// MARK: - Library: songs and playlists

struct LibraryPage: View {
    @AppStorage("watch.onlyDownloaded") private var onlyDownloaded = false

    var body: some View {
        let library = WatchLibrary.shared
        let accent = WatchModel.shared.accent
        List {
            Section {
                NavigationLink(value: WatchRoute.songs) {
                    Label("songs_title", systemImage: "music.note")
                }
                NavigationLink(value: WatchRoute.downloads) {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("watch_downloaded")
                            let incoming = WatchModel.shared.incomingIDs.count
                            Text(verbatim: "\(library.downloads.count) · \(Self.size(library.downloadBytes))" + (incoming > 0 ? " · ↓\(incoming)" : ""))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.down.circle.fill")
                    }
                }
                Toggle("watch_only_downloaded", isOn: $onlyDownloaded)
                    .tint(accent)
            }

            let playlists = visiblePlaylists
            if !playlists.isEmpty {
                Section("playlists_title") {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: WatchRoute.playlist(playlist.id)) {
                            PlaylistRow(playlist: playlist)
                        }
                    }
                }
            }

            if library.catalog == nil {
                Section {
                    Text("watch_open_iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(Text("watch_library"))
        .containerBackground(for: .tabView) {
            LinearGradient(colors: [accent.opacity(0.35), .black], startPoint: .top, endPoint: .bottom)
        }
    }

    private var visiblePlaylists: [WatchPlaylist] {
        let library = WatchLibrary.shared
        guard onlyDownloaded else { return library.playlists }
        return library.playlists.filter { $0.songIDs.contains { library.isDownloaded($0) } }
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct PlaylistRow: View {
    let playlist: WatchPlaylist

    var body: some View {
        let library = WatchLibrary.shared
        let kept = library.keptPlaylistIDs.contains(playlist.id)
        HStack(spacing: 8) {
            CoverView(image: playlist.songIDs.prefix(6).compactMap { ArtworkCache.image(for: $0) }.first, size: 30, symbol: "music.note.list")
            VStack(alignment: .leading, spacing: 1) {
                Text(playlist.name)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    if kept {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(WatchModel.shared.accent)
                    }
                    Text(verbatim: "\(playlist.songIDs.count)")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - A list of songs (all songs, or a playlist)

struct SongListView: View {
    let title: String
    let songs: [WatchSong]
    let playlist: WatchPlaylist?

    @AppStorage("watch.onlyDownloaded") private var onlyDownloaded = false

    private var visible: [WatchSong] {
        guard onlyDownloaded else { return songs }
        let library = WatchLibrary.shared
        return songs.filter { library.isDownloaded($0.id) }
    }

    var body: some View {
        let library = WatchLibrary.shared
        let model = WatchModel.shared
        let shown = visible
        List {
            if !shown.isEmpty {
                Section {
                    HStack(spacing: 6) {
                        RoundButton(symbol: "play.fill", label: "watch_play", accent: model.accent) {
                            model.play(playable(shown))
                        }
                        RoundButton(symbol: "shuffle", label: "watch_shuffle", accent: model.accent) {
                            model.play(playable(shown), shuffle: true)
                        }
                    }
                    .listRowBackground(Color.clear)

                    if let playlist {
                        Toggle(isOn: Binding(
                            get: { library.keptPlaylistIDs.contains(playlist.id) },
                            set: { library.setKept(playlist, $0) }
                        )) {
                            Label("watch_keep", systemImage: "arrow.down.circle")
                        }
                        .tint(model.accent)
                    }
                }
            }

            Section {
                ForEach(shown) { song in
                    Button {
                        let queue = playable(shown)
                        model.play(queue, start: queue.firstIndex(where: { $0.id == song.id }) ?? 0)
                    } label: {
                        SongRow(song: song)
                    }
                    .disabled(!isPlayable(song))
                    .swipeActions(edge: .trailing) {
                        downloadSwipe(song)
                    }
                }
            }

            if shown.isEmpty {
                Text(onlyDownloaded ? LocalizedStringKey("watch_no_downloads") : LocalizedStringKey("watch_open_iphone"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(title)
    }

    /// Without the iPhone, only what is on the Watch plays.
    private func playable(_ songs: [WatchSong]) -> [WatchSong] {
        guard !WatchConnection.shared.isReachable else { return songs }
        return songs.filter { isPlayable($0) }
    }

    private func isPlayable(_ song: WatchSong) -> Bool {
        WatchConnection.shared.isReachable || WatchLibrary.shared.localURL(for: song.id) != nil
    }
}

/// Download, or remove from the Watch (swipe actions need the buttons themselves).
@MainActor @ViewBuilder
private func downloadSwipe(_ song: WatchSong) -> some View {
    let library = WatchLibrary.shared
    if library.isDownloaded(song.id) {
        Button(role: .destructive) {
            library.remove([song.id])
            WatchConnection.shared.reportDevice()
        } label: {
            Label("watch_remove", systemImage: "trash")
        }
    } else if WatchModel.shared.isIncoming(song.id) {
        Button(role: .destructive) {
            library.cancel([song.id])
        } label: {
            Label("watch_stop", systemImage: "stop.fill")
        }
    } else {
        Button {
            library.download([song.id])
        } label: {
            Label("watch_download", systemImage: "arrow.down.circle")
        }
        .tint(WatchModel.shared.accent)
    }
}

struct SongRow: View {
    let song: WatchSong

    var body: some View {
        let library = WatchLibrary.shared
        let model = WatchModel.shared
        let playable = WatchConnection.shared.isReachable || library.localURL(for: song.id) != nil
        HStack(spacing: 8) {
            CoverView(image: ArtworkCache.image(for: song.id), size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .foregroundStyle(isCurrent ? model.accent : .primary)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if library.isDownloaded(song.id) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(model.accent)
            } else if model.isIncoming(song.id) {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 14, height: 14)
            }
        }
        .opacity(playable ? 1 : 0.4)
    }

    private var isCurrent: Bool {
        switch WatchModel.shared.device {
        case .phone: return WatchConnection.shared.phoneState?.songID == song.id
        case .watch: return WatchPlayer.shared.current?.id == song.id
        }
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

// MARK: - On this Watch

struct DownloadsView: View {
    @State private var confirmRemoveAll = false

    var body: some View {
        let library = WatchLibrary.shared
        let model = WatchModel.shared
        let songs = library.downloads.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        List {
            Section {
                Text(verbatim: "\(songs.count) · \(LibraryPage.size(library.downloadBytes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                if !songs.isEmpty {
                    HStack(spacing: 6) {
                        RoundButton(symbol: "play.fill", label: "watch_play", accent: model.accent) { model.play(songs) }
                        RoundButton(symbol: "shuffle", label: "watch_shuffle", accent: model.accent) { model.play(songs, shuffle: true) }
                    }
                    .listRowBackground(Color.clear)
                }
            }

            let incoming = model.incomingIDs.compactMap { library.song($0) }
            if !incoming.isEmpty {
                Section {
                    ForEach(incoming.prefix(30)) { song in
                        HStack(spacing: 6) {
                            SongRow(song: song)
                            Button {
                                library.cancel([song.id])
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("watch_stop"))
                        }
                    }
                    Button(role: .destructive) {
                        library.cancel(nil)
                    } label: {
                        Label("watch_stop_all", systemImage: "stop.fill")
                    }
                } header: {
                    Text("watch_incoming")
                }
            }

            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    Button {
                        model.play(songs, start: index)
                    } label: {
                        SongRow(song: song)
                    }
                    .swipeActions(edge: .trailing) {
                        downloadSwipe(song)
                    }
                }
            }

            if songs.isEmpty {
                Text("watch_no_downloads")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    Button(role: .destructive) {
                        confirmRemoveAll = true
                    } label: {
                        Label("watch_remove_all", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(Text("watch_downloaded"))
        .confirmationDialog(Text("watch_remove_all"), isPresented: $confirmRemoveAll) {
            Button(role: .destructive) {
                // Kept playlists would come back: they stop being kept.
                for playlist in library.playlists where library.keptPlaylistIDs.contains(playlist.id) {
                    library.setKept(playlist, false)
                }
                library.removeAll()
            } label: {
                Text("watch_remove_all")
            }
        }
    }
}

// MARK: - Choosing the device

struct DevicePicker: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let model = WatchModel.shared
        let connection = WatchConnection.shared
        NavigationStack {
            List {
                Button {
                    model.choose(.phone)
                    dismiss()
                } label: {
                    DeviceRow(symbol: "iphone", title: "iPhone", detail: phoneDetail, selected: model.device == .phone)
                }
                .disabled(!connection.isReachable && connection.phoneState == nil)

                Button {
                    model.choose(.watch)
                    dismiss()
                } label: {
                    DeviceRow(symbol: "applewatch", title: "Apple Watch",
                              detail: String(localized: "watch_device_watch_detail"), selected: model.device == .watch)
                }

                if model.device == .watch {
                    Button {
                        WatchPlayer.shared.chooseHeadphones()
                    } label: {
                        Label("watch_headphones", systemImage: "airpods")
                    }
                }
            }
            .navigationTitle(Text("watch_device_title"))
        }
        .tint(model.accent)
    }

    private var phoneDetail: String {
        let connection = WatchConnection.shared
        guard connection.isReachable else { return String(localized: "watch_iphone_unreachable") }
        if let state = connection.phoneState, !state.title.isEmpty {
            return (state.isPlaying ? "▶︎ " : "") + state.title
        }
        return String(localized: "watch_iphone_detail")
    }
}

private struct DeviceRow: View {
    let symbol: String
    let title: String
    let detail: String
    let selected: Bool

    var body: some View {
        let accent = WatchModel.shared.accent
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(selected ? accent : .secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title)
                    .foregroundStyle(selected ? accent : .primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .foregroundStyle(accent)
            }
        }
    }
}

// MARK: - Covers

struct CoverView: View {
    let image: UIImage?
    let size: CGFloat
    var symbol = "music.note"

    init(image: UIImage?, size: CGFloat, symbol: String = "music.note") {
        self.image = image
        self.size = size
        self.symbol = symbol
    }

    init(data: Data?, size: CGFloat) {
        self.init(image: data.flatMap(UIImage.init(data:)), size: size)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [WatchModel.shared.accent.opacity(0.6), .gray.opacity(0.35)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
    }
}

/// Small covers, decoded once.
@MainActor
enum ArtworkCache {
    private static var images: [UUID: UIImage] = [:]
    private static var order: [UUID] = []
    private static let limit = 80

    static func data(for id: UUID) -> Data? {
        WatchLibrary.shared.artwork(for: id)
    }

    static func image(for id: UUID) -> UIImage? {
        if let image = images[id] { return image }
        guard let data = WatchLibrary.shared.artwork(for: id), let image = UIImage(data: data) else { return nil }
        images[id] = image
        order.append(id)
        if order.count > limit {
            images[order.removeFirst()] = nil
        }
        return image
    }
}
