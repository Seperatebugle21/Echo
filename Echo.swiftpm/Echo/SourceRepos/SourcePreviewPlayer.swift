import AVFoundation
import Observation

/// Plays a short preview of a source's track (at most 30 seconds), pausing Echo's own playback.
@MainActor
@Observable
final class SourcePreviewPlayer {
    static let shared = SourcePreviewPlayer()
    static let maximumLength: Double = 30

    private(set) var playingID: String?
    private(set) var loadingID: String?
    private(set) var failedID: String?

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var observers: [Any] = []
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    func toggle(_ track: SourceTrack, in installed: InstalledExtension) {
        if playingID == track.id || loadingID == track.id { stop(); return }
        stop()
        loadingID = track.id
        failedID = nil
        Task {
            let url = try? await ExtensionHost.shared.resolvePreview(track, in: installed)
            guard loadingID == track.id else { return }
            loadingID = nil
            guard let url else { failedID = track.id; return }
            play(url, id: track.id)
        }
    }

    func stop() {
        player?.pause()
        if let player { observers.forEach(player.removeTimeObserver) }
        observers = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player = nil
        playingID = nil
        loadingID = nil
    }

    private func play(_ url: URL, id: String) {
        if AudioPlayerManager.shared.isPlaying { AudioPlayerManager.shared.setPlaybackDesired(false) }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        playingID = id
        let limit = CMTime(seconds: Self.maximumLength, preferredTimescale: 600)
        observers.append(player.addBoundaryTimeObserver(forTimes: [NSValue(time: limit)], queue: .main) { [weak self] in
            Task { @MainActor in self?.stop() }
        })
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) {
            [weak self] _ in Task { @MainActor in self?.stop() }
        }
        player.play()
    }
}
