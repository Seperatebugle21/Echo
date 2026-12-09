import SwiftUI

// ============================================================
// MARK: - Covers
// ============================================================

enum EchoStationColors {
    /// Gradient pairs for text covers.
    static let palettes: [(Color, Color)] = [
        (Color(red: 0.98, green: 0.36, blue: 0.42), Color(red: 0.55, green: 0.17, blue: 0.62)),
        (Color(red: 0.16, green: 0.62, blue: 0.95), Color(red: 0.12, green: 0.22, blue: 0.62)),
        (Color(red: 0.99, green: 0.69, blue: 0.21), Color(red: 0.92, green: 0.30, blue: 0.20)),
        (Color(red: 0.20, green: 0.80, blue: 0.60), Color(red: 0.05, green: 0.40, blue: 0.45)),
        (Color(red: 0.62, green: 0.45, blue: 0.98), Color(red: 0.25, green: 0.18, blue: 0.55)),
        (Color(red: 0.95, green: 0.45, blue: 0.75), Color(red: 0.98, green: 0.62, blue: 0.40)),
        (Color(red: 0.30, green: 0.32, blue: 0.40), Color(red: 0.08, green: 0.09, blue: 0.14)),
        (Color(red: 0.55, green: 0.85, blue: 0.30), Color(red: 0.10, green: 0.50, blue: 0.30)),
    ]
}

/// A station's cover: four covers, a colored card with its name, or one artist.
/// With `images` it draws from them (for saving as a playlist cover);
/// otherwise covers load like everywhere else.
struct EchoStationCover: View {
    let station: EchoStation
    var images: [UUID: UIImage]? = nil
    var showsTitle = true

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size.width
            ZStack(alignment: .bottomLeading) {
                switch station.cover {
                case .grid:
                    grid(size: size)
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                    if showsTitle { caption(size: size, color: .white) }
                case .text(let palette, let symbol):
                    let colors = EchoStationColors.palettes[palette % EchoStationColors.palettes.count]
                    LinearGradient(colors: [colors.0, colors.1], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.55, weight: .bold))
                        .foregroundStyle(.white.opacity(0.16))
                        .rotationEffect(.degrees(-12))
                        .offset(x: size * 0.42, y: -size * 0.45)
                    if showsTitle { caption(size: size, color: .white, large: true) }
                case .artist(let songID):
                    artwork(songID, pixels: 600)
                        .frame(width: size, height: size)
                        .clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                    if showsTitle { caption(size: size, color: .white, large: true) }
                }
            }
            .frame(width: size, height: size)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func caption(size: CGFloat, color: Color, large: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: size * 0.02) {
            Text("station_label")
                .font(.system(size: max(8, size * 0.065), weight: .heavy))
                .tracking(1.2)
                .textCase(.uppercase)
                .foregroundStyle(color.opacity(0.85))
            Text(station.title)
                .font(.system(size: max(12, size * (large ? 0.13 : 0.11)), weight: .heavy))
                .foregroundStyle(color)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
        }
        .padding(size * 0.08)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func grid(size: CGFloat) -> some View {
        let ids = station.coverSongIDs
        if ids.count >= 4 {
            let half = size / 2
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    artwork(ids[0], pixels: 300).frame(width: half, height: half).clipped()
                    artwork(ids[1], pixels: 300).frame(width: half, height: half).clipped()
                }
                HStack(spacing: 0) {
                    artwork(ids[2], pixels: 300).frame(width: half, height: half).clipped()
                    artwork(ids[3], pixels: 300).frame(width: half, height: half).clipped()
                }
            }
        } else if let first = ids.first {
            artwork(first, pixels: 600).frame(width: size, height: size).clipped()
        } else {
            LinearGradient(colors: [EchoStationColors.palettes[1].0, EchoStationColors.palettes[1].1],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    @ViewBuilder private func artwork(_ id: UUID, pixels: Int) -> some View {
        if let images {
            if let image = images[id] {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color.gray.opacity(0.3))
            }
        } else if let song = MusicLibraryManager.shared.song(withID: id) {
            SongCoverImage(song: song, pixels: pixels)
        } else {
            Rectangle().fill(.thinMaterial)
        }
    }
}

extension EchoStation {
    /// The cover as a JPEG, for the playlist made from this station.
    @MainActor func renderedCover() -> Data? {
        var images: [UUID: UIImage] = [:]
        var ids = coverSongIDs
        if case .artist(let songID) = cover { ids.append(songID) }
        for id in ids {
            if let data = SongArtworkStore.shared.data(for: id, kind: .image) ?? SongArtworkStore.shared.data(for: id, kind: .cover),
               let image = UIImage(data: data) {
                images[id] = image
            }
        }
        let renderer = ImageRenderer(content: EchoStationCover(station: self, images: images).frame(width: 600, height: 600))
        renderer.scale = 1
        return renderer.uiImage?.jpegData(compressionQuality: 0.88)
    }
}

// ============================================================
// MARK: - Home rail
// ============================================================

struct HomeStationsSection: View {
    let width: CGFloat
    let available: [Song]
    @State private var stations = EchoStations.shared

    var body: some View {
        Group {
            if !stations.stations.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HomeSectionTitle(title: "home_stations").padding(.horizontal, 20)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(stations.stations) { station in
                                NavigationLink {
                                    EchoStationView(station: station)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        EchoStationCover(station: station)
                                            .frame(width: width, height: width)
                                            .clipShape(.rect(cornerRadius: 16, style: .continuous))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                                            }
                                        Text(station.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .frame(width: width, alignment: .leading)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(HomePressStyle())
                                .echoRailItem()
                            }
                        }
                        .padding(.horizontal, 20)
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
        .task(id: "\(available.count)|\(EchoStations.day())") {
            await stations.prepare(songs: available)
        }
    }
}

// ============================================================
// MARK: - Station page
// ============================================================

struct EchoStationView: View {
    let station: EchoStation
    @Environment(AudioPlayerManager.self) private var player
    @State private var library = MusicLibraryManager.shared
    @State private var saved: Playlist?
    @State private var showSaved = false

    private var songs: [Song] { EchoStations.shared.songs(in: station) }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    EchoStationCover(station: station)
                        .frame(maxWidth: 260)
                        .clipShape(.rect(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                        .frame(maxWidth: .infinity)
                    Text(station.title)
                        .font(.title.bold())
                    Text(station.subtitle)
                        .foregroundStyle(.secondary)
                    Text("station_daily_note")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                    HStack(spacing: 12) {
                        Button {
                            play(shuffle: false)
                        } label: {
                            Label("action_play_now", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            play(shuffle: true)
                        } label: {
                            Label("smart_shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    Button {
                        save()
                    } label: {
                        Label(saved == nil ? "station_add_library" : "station_added", systemImage: saved == nil ? "plus.circle" : "checkmark.circle.fill")
                    }
                    .disabled(saved != nil)
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(songs) { song in
                    Button {
                        play(from: song)
                    } label: {
                        LibrarySongRow(song: song)
                    }
                    .buttonStyle(.plain)
                    .songLongPressOptions(song)
                }
            }
        }
        .echoBackground()
        .navigationTitle(station.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("station_added_title", isPresented: $showSaved) {
            Button("action_done", role: .cancel) {}
        } message: {
            Text("station_added_message")
        }
    }

    private func play(shuffle: Bool) {
        let list = shuffle ? songs.shuffled() : songs
        guard let first = list.first else { return }
        start(first, queue: list)
    }

    private func play(from song: Song) {
        start(song, queue: songs)
    }

    private func start(_ song: Song, queue: [Song]) {
        guard let url = library.getURL(for: song) else { return }
        player.lastPlaybackDirection = .fade
        player.play(song: song, url: url, queue: queue)
        player.allSongs = library.songs
        player.fillAutoNext(from: library.songs)
    }

    /// A copy in Playlists that keeps these songs; the station itself moves on tomorrow.
    private func save() {
        let playlist = library.createPlaylist(name: station.title, imageData: station.renderedCover())
        for song in songs { library.addSong(song, to: playlist) }
        saved = playlist
        showSaved = true
    }
}
