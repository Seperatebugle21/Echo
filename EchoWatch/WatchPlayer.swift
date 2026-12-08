import AVFoundation
import Foundation
import MediaPlayer
import UIKit

// MARK: - Playing on the Watch itself
//
// Its own player, apart from the iPhone: songs on the Watch play right away,
// others come from the iPhone first. Sound goes to AirPods or other Bluetooth
// headphones; watchOS asks which ones when none are connected.

@MainActor
@Observable
final class WatchPlayer {
    static let shared = WatchPlayer()

    private(set) var queue: [WatchSong] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    /// Waiting for the song to come from the iPhone.
    private(set) var isWaiting = false
    /// The last song could not play (no iPhone nearby, no headphones).
    private(set) var problem: String?
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    var volume: Double = 1 { didSet { player.volume = Float(volume) } }
    private(set) var shuffle = false
    var repeatMode: WatchRepeat = .off
    /// The order before shuffling, to go back to.
    @ObservationIgnored private var originalQueue: [WatchSong] = []

    var current: WatchSong? { queue.indices.contains(index) ? queue[index] : nil }
    var upcoming: WatchSong? {
        if queue.indices.contains(index + 1) { return queue[index + 1] }
        return repeatMode == .all ? queue.first : nil
    }

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var waitTimeout: Task<Void, Never>?

    init() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.elapsed = seconds }
                if let item = self.player.currentItem, item.duration.seconds.isFinite, item.duration.seconds > 0 {
                    self.duration = item.duration.seconds
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.next(automatic: true) }
        }
        setupRemoteCommands()
    }

    // MARK: Playing

    func play(_ songs: [WatchSong], start: Int, shuffle: Bool = false) {
        guard !songs.isEmpty else { return }
        originalQueue = songs
        var list = songs
        var first = min(max(0, start), songs.count - 1)
        if shuffle {
            list.shuffle()
            first = 0
        }
        self.shuffle = shuffle
        queue = list
        index = first
        activateSession { [weak self] in self?.load() }
    }

    /// Shuffles what comes after this song, or puts the list back in order.
    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard let song = current else { return }
        if on {
            queue = [song] + queue.filter { $0.id != song.id }.shuffled()
            index = 0
        } else {
            queue = originalQueue.isEmpty ? queue : originalQueue
            index = queue.firstIndex(where: { $0.id == song.id }) ?? 0
        }
        prefetchNext()
    }

    func togglePlayPause() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        if player.currentItem == nil { activateSession { [weak self] in self?.load() }; return }
        activateSession { [weak self] in
            guard let self else { return }
            self.player.play()
            self.isPlaying = true
            self.updateNowPlaying()
        }
    }

    func next(automatic: Bool = false) {
        if automatic && repeatMode == .one {
            seek(to: 0)
            player.play()
            return
        }
        guard index + 1 < queue.count else {
            if repeatMode == .all && !queue.isEmpty {
                index = 0
                load()
                return
            }
            // The end of the list.
            player.pause()
            player.seek(to: .zero)
            isPlaying = false
            if automatic { index = 0 }
            updateNowPlaying()
            return
        }
        index += 1
        load()
    }

    func previous() {
        if elapsed > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            load()
        }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
        elapsed = max(0, seconds)
        updateNowPlaying()
    }

    /// Starts the current song: from the Watch, or once it came from the iPhone.
    private func load() {
        guard let song = current else { return }
        waitTimeout?.cancel()
        problem = nil
        elapsed = 0
        duration = 0
        if let url = WatchLibrary.shared.localURL(for: song.id) {
            isWaiting = false
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.volume = Float(volume)
            player.play()
            isPlaying = true
            updateNowPlaying()
            prefetchNext()
            return
        }
        // Not on the Watch: the iPhone sends it.
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        guard WatchConnection.shared.isReachable else {
            skipUnavailable()
            return
        }
        isWaiting = true
        updateNowPlaying()
        WatchLibrary.shared.stream(song.id)
        // Nothing after a minute and a half: the next song that is on the Watch.
        waitTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard let self, !Task.isCancelled, self.isWaiting, self.current?.id == song.id else { return }
            self.isWaiting = false
            self.skipUnavailable()
        }
    }

    /// Without the iPhone, plays on with the next song that is on the Watch.
    private func skipUnavailable() {
        problem = String(localized: "watch_unavailable")
        let library = WatchLibrary.shared
        if let next = queue.indices.dropFirst(index + 1).first(where: { library.localURL(for: queue[$0].id) != nil }) {
            index = next
            load()
        } else {
            isPlaying = false
            updateNowPlaying()
        }
    }

    /// The song from the iPhone arrived.
    func fileArrived(_ id: UUID) {
        guard isWaiting, current?.id == id else { return }
        load()
    }

    /// The next song comes over while this one plays, so there is no pause between them.
    private func prefetchNext() {
        guard let next = upcoming, WatchLibrary.shared.localURL(for: next.id) == nil else { return }
        WatchLibrary.shared.stream(next.id)
    }

    // MARK: Audio session

    /// Long-form audio goes to Bluetooth headphones; without them, watchOS shows its picker.
    private func activateSession(then start: @escaping @MainActor () -> Void) {
        if sessionActive { start(); return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        } catch {
            problem = error.localizedDescription
            return
        }
        session.activate(options: []) { [weak self] success, _ in
            Task { @MainActor in
                guard let self else { return }
                self.sessionActive = success
                if success {
                    start()
                } else {
                    self.problem = String(localized: "watch_no_headphones")
                    self.isPlaying = false
                }
            }
        }
    }

    /// Shows watchOS's headphone picker again (to choose other AirPods).
    func chooseHeadphones() {
        sessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false)
        let wasPlaying = isPlaying
        if wasPlaying { player.pause() }
        activateSession { [weak self] in
            guard let self, wasPlaying else { return }
            self.player.play()
            self.isPlaying = true
        }
    }

    // MARK: Now Playing and controls outside the app

    private func updateNowPlaying() {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let data = WatchLibrary.shared.artwork(for: song.id), let image = UIImage(data: data) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}
