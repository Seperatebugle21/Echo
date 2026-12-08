import SwiftUI

// MARK: - What the Watch controls: the iPhone, or its own player

enum PlaybackDevice: String {
    /// Remote for the iPhone.
    case phone
    /// The Watch plays itself (AirPods, Bluetooth headphones).
    case watch
}

@MainActor
@Observable
final class WatchModel {
    static let shared = WatchModel()

    var device: PlaybackDevice {
        didSet { UserDefaults.standard.set(device.rawValue, forKey: Self.deviceKey) }
    }
    /// Echo's accent color, as the iPhone uses it.
    var accentHex: String {
        didSet {
            guard accentHex != oldValue else { return }
            UserDefaults.standard.set(accentHex, forKey: Self.accentKey)
        }
    }
    /// The navigation stack of the library, emptied to show Now Playing.
    var path: [WatchRoute] = []
    /// The page shown in the vertical pager.
    var page: WatchPage = .nowPlaying
    /// Now Playing, or the options to its left.
    var side: NowPlayingSide = .player
    var choosingDevice = false
    /// Favorites changed here, until the iPhone confirms them.
    private var favoriteOverrides: [UUID: Bool] = [:]

    private static let deviceKey = "watch.device"
    private static let accentKey = "watch.accent"

    init() {
        device = PlaybackDevice(rawValue: UserDefaults.standard.string(forKey: Self.deviceKey) ?? "") ?? .phone
        accentHex = UserDefaults.standard.string(forKey: Self.accentKey) ?? "FF3B30"
    }

    var accent: Color { Color(hex: accentHex) }

    // MARK: Choosing the device

    /// The iPhone started playing: its controls come first, unless the Watch plays itself.
    func phoneStartedPlaying() {
        guard !WatchPlayer.shared.isPlaying else { return }
        device = .phone
    }

    /// Opening the app: whatever plays comes first.
    func autoChoose() {
        if WatchPlayer.shared.isPlaying {
            device = .watch
        } else if WatchConnection.shared.phoneState?.isPlaying == true {
            device = .phone
        } else if device == .phone && !WatchConnection.shared.isReachable && WatchPlayer.shared.current != nil {
            device = .watch
        }
    }

    func choose(_ device: PlaybackDevice) {
        self.device = device
        if device == .phone {
            // The Watch's own player stops; the iPhone goes on as it was.
            WatchPlayer.shared.pause()
            WatchConnection.shared.send(.requestState)
        }
    }

    // MARK: Playing

    func play(_ songs: [WatchSong], start: Int = 0, shuffle: Bool = false) {
        guard !songs.isEmpty else { return }
        if device == .phone && WatchConnection.shared.isReachable {
            WatchPlayer.shared.pause()
            WatchConnection.shared.send(.play(songIDs: songs.map(\.id), start: start, shuffle: shuffle)) { [weak self] in
                // The iPhone did not answer: the Watch plays it.
                self?.playOnWatch(songs, start: start, shuffle: shuffle)
            }
        } else {
            playOnWatch(songs, start: start, shuffle: shuffle)
        }
        showNowPlaying()
    }

    private func playOnWatch(_ songs: [WatchSong], start: Int, shuffle: Bool) {
        device = .watch
        WatchPlayer.shared.play(songs, start: start, shuffle: shuffle)
    }

    func showNowPlaying() {
        path = []
        side = .player
        withAnimation { page = .nowPlaying }
    }

    // MARK: Shuffle, repeat, favorite

    var currentSongID: UUID? {
        device == .phone ? WatchConnection.shared.phoneState?.songID : WatchPlayer.shared.current?.id
    }

    var shuffle: Bool {
        device == .phone ? WatchConnection.shared.phoneState?.shuffle == true : WatchPlayer.shared.shuffle
    }

    var repeatMode: WatchRepeat {
        device == .phone ? WatchConnection.shared.phoneState?.repeatMode ?? .off : WatchPlayer.shared.repeatMode
    }

    var isFavorite: Bool {
        guard let id = currentSongID else { return false }
        if let override = favoriteOverrides[id] { return override }
        if device == .phone { return WatchConnection.shared.phoneState?.isFavorite == true }
        let favorites = WatchLibrary.shared.playlists.first { $0.id == WatchLink.favoritesID }
        return favorites?.songIDs.contains(id) == true
    }

    /// Favorites live on the iPhone.
    var canFavorite: Bool { currentSongID != nil && WatchConnection.shared.isReachable }

    func toggleShuffle() {
        if device == .phone {
            WatchConnection.shared.send(.setShuffle(!shuffle))
        } else {
            WatchPlayer.shared.setShuffle(!shuffle)
        }
    }

    func cycleRepeat() {
        let next = repeatMode.next
        if device == .phone {
            WatchConnection.shared.send(.setRepeat(next))
        } else {
            WatchPlayer.shared.repeatMode = next
        }
    }

    func toggleFavorite() {
        guard let id = currentSongID else { return }
        let favorite = !isFavorite
        favoriteOverrides[id] = favorite
        WatchConnection.shared.send(.setFavorite(id: id, favorite: favorite)) { [weak self] in
            self?.favoriteOverrides[id] = nil
        }
    }

    func phoneStateArrived(_ state: WatchPhoneState) {
        if let id = state.songID, favoriteOverrides[id] == state.isFavorite { favoriteOverrides[id] = nil }
    }

    func catalogChanged() {
        favoriteOverrides = [:]
    }

    // MARK: Songs on their way to the Watch

    /// What comes to the Watch to keep: sent by the iPhone, or asked here.
    var incomingIDs: [UUID] {
        let library = WatchLibrary.shared
        var ids = WatchConnection.shared.phoneState?.sendingIDs ?? []
        let listed = Set(ids)
        ids += library.pending.filter { !listed.contains($0) }.sorted { $0.uuidString < $1.uuidString }
        return ids.filter { !library.stopped.contains($0) && !library.isDownloaded($0) }
    }

    func isIncoming(_ id: UUID) -> Bool {
        let library = WatchLibrary.shared
        guard !library.stopped.contains(id), !library.isDownloaded(id) else { return false }
        return library.pending.contains(id) || WatchConnection.shared.phoneState?.sendingIDs.contains(id) == true
    }

    // MARK: Controls for whichever device is chosen

    var isPlaying: Bool {
        device == .phone ? WatchConnection.shared.phoneState?.isPlaying == true : WatchPlayer.shared.isPlaying
    }

    func togglePlayPause() {
        if device == .phone { WatchConnection.shared.send(.togglePlayPause) } else { WatchPlayer.shared.togglePlayPause() }
    }

    func next() {
        if device == .phone { WatchConnection.shared.send(.next) } else { WatchPlayer.shared.next() }
    }

    func previous() {
        if device == .phone { WatchConnection.shared.send(.previous) } else { WatchPlayer.shared.previous() }
    }
}

enum NowPlayingSide: Hashable {
    case options, player
}

enum WatchPage: Hashable {
    case nowPlaying, library
}

enum WatchRoute: Hashable {
    case songs
    case playlist(UUID)
    case downloads
}

extension Color {
    /// "RRGGBB", as Echo stores its accent color.
    init(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        let rgb = UInt32(value, radix: 16) ?? 0xFF3B30
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
