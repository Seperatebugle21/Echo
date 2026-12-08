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
        withAnimation { page = .nowPlaying }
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
