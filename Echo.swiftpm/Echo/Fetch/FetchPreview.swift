import AVFoundation
import SwiftUI

// ============================================================
// MARK: - Song previews
// ============================================================
//
// A short preview of a search result, without downloading it: the
// source's own preview (Mornye) when it has one, else Apple's 30-second
// preview of the same song. Echo's playback pauses while a preview plays
// and continues afterwards.

@MainActor
@Observable
final class FetchPreviewPlayer {

    static let shared = FetchPreviewPlayer()

    /// The song whose preview is loading or playing.
    private(set) var activeKey: String?
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    /// Songs without any preview, so their button is not offered again.
    private(set) var unavailable: Set<String> = []

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var resumeEcho = false

    private init() {}

    func isPlaying(_ key: String) -> Bool { activeKey == key && !isLoading }

    /// Plays the preview, or stops it when it is the one playing.
    func toggle(key: String, title: String, artist: String, previewURL: URL? = nil, mornyeTrack: String? = nil) {
        if activeKey == key {
            stop()
            return
        }
        stop()
        activeKey = key
        isLoading = true
        progress = 0
        loadTask = Task { [weak self] in
            let url = await Self.resolve(title: title, artist: artist, previewURL: previewURL, mornyeTrack: mornyeTrack)
            guard let self, !Task.isCancelled, self.activeKey == key else { return }
            guard let url else {
                self.unavailable.insert(key)
                self.stop()
                return
            }
            self.start(url)
        }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        let wasActive = activeKey != nil
        activeKey = nil
        isLoading = false
        progress = 0
        if wasActive, resumeEcho {
            resumeEcho = false
            if !AudioPlayerManager.shared.isPlaying { AudioPlayerManager.shared.togglePlayPause() }
        }
    }

    private func start(_ url: URL) {
        let echo = AudioPlayerManager.shared
        if echo.isPlaying {
            resumeEcho = true
            echo.togglePlayPause()
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let duration = self.player?.currentItem?.duration.seconds,
                      duration.isFinite, duration > 0 else { return }
                if self.isLoading, time.seconds > 0 { self.isLoading = false }
                self.progress = min(1, time.seconds / duration)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        player.play()
    }

    // MARK: Finding a preview

    private static func resolve(title: String, artist: String, previewURL: URL?, mornyeTrack: String?) async -> URL? {
        if let previewURL, previewURL.scheme == "https" || previewURL.scheme == "http" { return previewURL }
        if let mornyeTrack, MornyePresenter.isIncluded,
           let url = try? await MornyeDownloader.shared.previewURL(track: mornyeTrack) {
            return url
        }
        return await applePreview(title: title, artist: artist)
    }

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            let trackName: String?
            let artistName: String?
            let previewUrl: String?
        }
        let results: [Item]
    }

    /// Apple's preview of the song, matched by title and artist.
    private static func applePreview(title: String, artist: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }
        let wantedTitle = plain(title)
        let wantedArtist = plain(artist)
        let candidates = decoded.results.filter { $0.previewUrl != nil }
        let match = candidates.first { item in
            let name = plain(item.trackName ?? "")
            let by = plain(item.artistName ?? "")
            return (name.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(name))
                && (by.contains(wantedArtist) || wantedArtist.contains(by))
        } ?? candidates.first { plain($0.trackName ?? "").hasPrefix(wantedTitle) }
        return match?.previewUrl.flatMap(URL.init(string:))
    }

    private static func plain(_ text: String) -> String {
        var base = text
        for marker in [" (", " [", " - "] {
            if let range = base.range(of: marker) { base = String(base[..<range.lowerBound]) }
        }
        return base.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// Play and stop for a song's preview, with how far it has played.
struct FetchPreviewButton: View {
    let key: String
    let title: String
    let artist: String
    var previewURL: URL? = nil
    var mornyeTrack: String? = nil
    var size: CGFloat = 30

    @State private var preview = FetchPreviewPlayer.shared

    var body: some View {
        let active = preview.activeKey == key
        Button {
            preview.toggle(key: key, title: title, artist: artist, previewURL: previewURL, mornyeTrack: mornyeTrack)
        } label: {
            ZStack {
                Circle()
                    .fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07))
                if active {
                    Circle()
                        .trim(from: 0, to: max(0.02, preview.progress))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: preview.progress)
                        .padding(1)
                }
                if active && preview.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: active ? "stop.fill" : "play.fill")
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(active ? Color.accentColor : Color.primary)
                        .offset(x: active ? 0 : 1)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.borderless)
        .disabled(preview.unavailable.contains(key))
        .opacity(preview.unavailable.contains(key) ? 0.3 : 1)
        .accessibilityLabel(Text(LocalizedStringKey(active ? "fetch_preview_stop" : "fetch_preview_play")))
    }
}
