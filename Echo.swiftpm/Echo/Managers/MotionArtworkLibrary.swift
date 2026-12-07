import AVFoundation
import CryptoKit
import Foundation
import Observation
import SwiftUI
import UIKit

// ============================================================
// MARK: - Animated covers
// ============================================================
//
// Some sources hand over an album's animated cover with a download, as
// Apple Music has them: a short looping video. Echo keeps one per album
// (and remembers which songs it belongs to) and plays it, silent and
// looping, in place of the still cover in Now Playing.

@MainActor
@Observable
final class MotionArtworkLibrary {

    static let shared = MotionArtworkLibrary()

    /// Whether Now Playing plays animated covers.
    static let enabledKey = "motionArtworkEnabled"

    struct Entry: Codable {
        var file: String
        var ratio: Double?
    }

    /// Changes when a cover is added, so Now Playing picks it up at once.
    private(set) var revision = 0

    @ObservationIgnored private var index: [String: Entry]
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let indexURL: URL

    private init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EchoMotionArtwork", isDirectory: true)
        indexURL = directory.appendingPathComponent("index.json")
        index = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: indexURL))) ?? [:]
    }

    /// Moves [url] into the store as [song]'s album's animated cover.
    func store(videoAt url: URL, ratio: Double?, for song: Song) {
        let album = Self.albumKey(song)
        let name = (album.map(Self.hash) ?? song.id.uuidString) + ".mp4"
        let destination = directory.appendingPathComponent(name)
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            do {
                try manager.moveItem(at: url, to: destination)
            } catch {
                try manager.copyItem(at: url, to: destination)
                try? manager.removeItem(at: url)
            }
        } catch {
            try? manager.removeItem(at: url)
            print("Animated cover not kept:", error.localizedDescription)
            return
        }
        let entry = Entry(file: name, ratio: ratio.flatMap { $0.isFinite && $0 > 0 ? $0 : nil })
        index["song:\(song.id.uuidString)"] = entry
        if let album { index["album:\(album)"] = entry }
        save()
        revision &+= 1
    }

    /// [song]'s animated cover: its own, else its album's.
    func artwork(for song: Song) -> (url: URL, ratio: Double?)? {
        _ = revision
        guard song.podcastEpisodeID == nil else { return nil }
        let entry = index["song:\(song.id.uuidString)"]
            ?? Self.albumKey(song).flatMap { index["album:\($0)"] }
        guard let entry else { return nil }
        return (directory.appendingPathComponent(entry.file), entry.ratio)
    }

    private func save() {
        let snapshot = index
        let url = indexURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func albumKey(_ song: Song) -> String? {
        guard let album = song.album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty else { return nil }
        return LibraryAlbumDestination(name: album, artist: song.artist).identity
    }

    private static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}


// MARK: - Playing one

/// A song's animated cover over its still cover: silent, looping, fading in
/// once its first frame is ready and paused while the music is.
struct MotionArtworkOverlay: View {
    let song: Song
    let playing: Bool

    @State private var library = MotionArtworkLibrary.shared
    @State private var ready = false
    @AppStorage(MotionArtworkLibrary.enabledKey) private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if enabled, !reduceMotion, let artwork = library.artwork(for: song) {
            MotionArtworkVideo(url: artwork.url, playing: playing) { isReady in
                if ready != isReady { ready = isReady }
            }
            .opacity(ready ? 1 : 0)
            .animation(.easeInOut(duration: 0.7), value: ready)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct MotionArtworkVideo: UIViewRepresentable {
    let url: URL
    let playing: Bool
    let onReady: (Bool) -> Void

    func makeUIView(context: Context) -> MotionArtworkPlayerView {
        MotionArtworkPlayerView()
    }

    func updateUIView(_ view: MotionArtworkPlayerView, context: Context) {
        view.onReady = onReady
        view.load(url)
        view.setPlaying(playing)
    }

    static func dismantleUIView(_ view: MotionArtworkPlayerView, coordinator: ()) {
        view.stop()
    }
}

final class MotionArtworkPlayerView: UIView {

    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    var onReady: ((Bool) -> Void)?

    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var url: URL?
    private var readiness: NSKeyValueObservation?
    private var wantsPlaying = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func load(_ url: URL) {
        guard url != self.url else { return }
        stop()
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let player = AVQueuePlayer()
        // Silent, and never part of the music's audio or AirPlay.
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        playerLayer.player = player
        self.player = player
        readiness = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { self?.onReady?(ready) }
        }
        if wantsPlaying { player.play() }
    }

    func setPlaying(_ playing: Bool) {
        wantsPlaying = playing
        if playing { player?.play() } else { player?.pause() }
    }

    func stop() {
        readiness = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        playerLayer.player = nil
        player = nil
        url = nil
    }
}
