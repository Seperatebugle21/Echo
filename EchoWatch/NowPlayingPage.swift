import SwiftUI

// MARK: - Now Playing
//
// Echo's style: the cover blurred behind everything, a big play button in the
// accent color, and the device it plays on underneath.

struct NowPlayingPage: View {
    @State private var crownVolume: Double = 1
    @State private var showVolume = false
    @State private var hideVolume: Task<Void, Never>?

    private var model: WatchModel { WatchModel.shared }
    private var player: WatchPlayer { WatchPlayer.shared }
    private var connection: WatchConnection { WatchConnection.shared }

    var body: some View {
        @Bindable var model = WatchModel.shared
        // Swiping right brings the options in from the left.
        TabView(selection: $model.side) {
            PlaybackOptionsPage()
                .tag(NowPlayingSide.options)
                .containerBackground(for: .tabView) { background }
            Group {
                if let info = nowPlaying {
                    content(info)
                } else {
                    empty
                }
            }
            .tag(NowPlayingSide.player)
            .containerBackground(for: .tabView) { background }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .containerBackground(for: .tabView) { background }
    }

    // MARK: What plays

    private struct Info {
        var id: UUID?
        var title: String
        var artist: String
        var artwork: Data?
    }

    private var nowPlaying: Info? {
        switch model.device {
        case .phone:
            guard let state = connection.phoneState, state.songID != nil || !state.title.isEmpty else { return nil }
            let artwork = connection.phoneArtwork.flatMap { $0.id == state.songID ? $0.data : nil }
            return Info(id: state.songID, title: state.title, artist: state.artist, artwork: artwork)
        case .watch:
            guard let song = player.current else { return nil }
            return Info(id: song.id, title: song.title, artist: song.artist, artwork: ArtworkCache.data(for: song.id))
        }
    }

    private func content(_ info: Info) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                CoverView(data: info.artwork, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(info.artist)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            progress

            Spacer(minLength: 0)

            controls

            Spacer(minLength: 0)

            footer
        }
        .padding(.horizontal, 4)
        .overlay(alignment: .trailing) {
            if showVolume { volumeIndicator }
        }
        .modifier(CrownVolume(enabled: model.device == .watch, volume: $crownVolume))
        .onAppear { crownVolume = player.volume }
        .onChange(of: crownVolume) { _, value in
            guard model.device == .watch, abs(value - player.volume) > 0.001 else { return }
            player.volume = value
            flashVolume()
        }
    }

    // MARK: Progress

    @ViewBuilder
    private var progress: some View {
        if model.device == .phone, let state = connection.phoneState {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ProgressBar(elapsed: state.elapsed(at: context.date), duration: state.duration, accent: model.accent)
            }
        } else if model.device == .watch {
            if player.isWaiting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("watch_waiting").font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else if let problem = player.problem {
                Text(problem)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ProgressBar(elapsed: player.elapsed, duration: player.duration, accent: model.accent)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack {
            Button { model.previous() } label: {
                Image(systemName: "backward.fill").font(.title3)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("watch_previous"))

            Button { model.togglePlayPause() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(model.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(model.isPlaying ? LocalizedStringKey("watch_pause") : LocalizedStringKey("watch_play")))

            Button { model.next() } label: {
                Image(systemName: "forward.fill").font(.title3)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("watch_next"))
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Image(systemName: model.device == .phone ? "iphone" : "applewatch")
            Text(verbatim: model.device == .phone ? "iPhone" : "Apple Watch")
                .lineLimit(1)
            if model.device == .phone && !connection.isReachable {
                Image(systemName: "wifi.slash")
            }
            Spacer(minLength: 0)
            if model.device == .watch {
                Button { player.chooseHeadphones() } label: {
                    Image(systemName: "airpods")
                        .frame(width: 30, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("watch_headphones"))
            }
        }
        .font(.caption2)
        .foregroundStyle(model.accent)
    }

    // MARK: Nothing playing

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.title)
                .foregroundStyle(model.accent)
            Text("watch_nothing_playing")
                .font(.headline)
                .multilineTextAlignment(.center)
            Button {
                withAnimation { model.page = .library }
            } label: {
                Text("watch_library")
            }
            .tint(model.accent)
        }
        .padding(.horizontal, 6)
    }

    // MARK: Background

    @ViewBuilder
    private var background: some View {
        ZStack {
            Color.black
            if let data = nowPlaying?.artwork, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 18)
                    .opacity(0.75)
            } else {
                LinearGradient(colors: [model.accent.opacity(0.45), .black], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
        }
    }

    // MARK: Volume (Digital Crown, on the Watch)

    private var volumeIndicator: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(model.accent)
                    .frame(height: proxy.size.height * crownVolume)
            }
        }
        .frame(width: 4, height: 60)
        .transition(.opacity)
    }

    private func flashVolume() {
        withAnimation(.easeOut(duration: 0.15)) { showVolume = true }
        hideVolume?.cancel()
        hideVolume = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { showVolume = false }
        }
    }
}

/// The crown changes the volume only when the Watch plays; otherwise it turns the pages.
private struct CrownVolume: ViewModifier {
    let enabled: Bool
    @Binding var volume: Double

    func body(content: Content) -> some View {
        if enabled {
            content
                .focusable()
                .digitalCrownRotation($volume, from: 0, through: 1, by: 0.05, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
        } else {
            content
        }
    }
}

struct ProgressBar: View {
    let elapsed: Double
    let duration: Double
    let accent: Color

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(accent)
                        .frame(width: duration > 0 ? proxy.size.width * min(1, max(0, elapsed / duration)) : 0)
                }
            }
            .frame(height: 4)
            HStack {
                Text(Self.time(elapsed))
                Spacer()
                Text(duration > 0 ? "-" + Self.time(max(0, duration - elapsed)) : "")
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? max(0, seconds) : 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Options, to the left of Now Playing

struct PlaybackOptionsPage: View {
    var body: some View {
        let model = WatchModel.shared
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                OptionButton(symbol: "shuffle", title: "watch_shuffle", isOn: model.shuffle) {
                    model.toggleShuffle()
                }
                OptionButton(symbol: model.repeatMode == .one ? "repeat.1" : "repeat", title: repeatTitle(model.repeatMode),
                             isOn: model.repeatMode != .off) {
                    model.cycleRepeat()
                }
            }
            HStack(spacing: 8) {
                OptionButton(symbol: model.isFavorite ? "heart.fill" : "heart", title: "watch_favorite", isOn: model.isFavorite) {
                    model.toggleFavorite()
                }
                .disabled(!model.canFavorite)
                OptionButton(symbol: model.device == .phone ? "iphone" : "applewatch", title: "watch_device_title", isOn: false) {
                    model.choosingDevice = true
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func repeatTitle(_ mode: WatchRepeat) -> LocalizedStringKey {
        switch mode {
        case .off: return "watch_repeat_off"
        case .all: return "watch_repeat_all"
        case .one: return "watch_repeat_one"
        }
    }
}

private struct OptionButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let isOn: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let accent = WatchModel.shared.accent
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isOn ? .white : accent)
                    .frame(width: 50, height: 50)
                    .background(isOn ? accent : .white.opacity(0.14), in: Circle())
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}
