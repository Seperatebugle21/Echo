import SwiftUI

/// A compact anchored popover keeps the native AirPlay route picker interactive.
struct NowPlayingOptionsButton: View {
    let song: Song
    let addToPlaylist: () -> Void
    let showLyrics: () -> Void
    @Environment(AudioPlayerManager.self) private var player
    @Environment(MusicLibraryManager.self) private var library
    @State private var expanded = false
    @State private var pending: Action?
    @State private var destination: Destination?
    private enum Action { case flow, shuffle, playlist, lyrics, artist, album, sleep }
    private enum Destination: String, Identifiable {
        case artist, album, sleep
        var id: String { rawValue }
    }

    var body: some View {
        Button { expanded = true } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .overlay(alignment: .topTrailing) {
                    if player.sleepTimer.isActive {
                        Image(systemName: "moon.fill").font(.caption2).foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("player_more_options")
        .popover(isPresented: $expanded, arrowEdge: .top) {
            ScrollView {
                VStack(spacing: 2) {
                    if song.podcastEpisodeID == nil {
                        action("smart_flow_start", icon: "waveform", .flow)
                        action(player.shuffleEnabled ? "player_shuffle_off" : "player_shuffle_on",
                               icon: "shuffle", .shuffle, selected: player.shuffleEnabled)
                        Divider().padding(.vertical, 5)
                        action("add_to_playlist_action", icon: "music.note.list", .playlist)
                        action("lyrics_action", icon: "quote.bubble", .lyrics)
                        Divider().padding(.vertical, 5)
                        action("player_go_artist", icon: "person", .artist)
                            .disabled(ArtistCredits.names(for: song).isEmpty)
                        action("player_go_album", icon: "square.stack", .album)
                            .disabled(album == nil)
                        Divider().padding(.vertical, 5)
                    } else if let id = song.podcastEpisodeID,
                              let episode = PodcastStore.shared.state.episodes[id] {
                        PodcastEpisodeMenu(episode: episode)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        Divider()
                    }
                    // The whole row opens AirPlay, like the other rows: the system
                    // route picker is stretched invisibly over it.
                    HStack {
                        Label("AirPlay", systemImage: "airplay.audio")
                        Spacer()
                    }
                    .padding(12).frame(minHeight: 44)
                    .overlay {
                        AirPlayButton(tintColor: .clear, activeTintColor: .clear)
                            .accessibilityLabel("AirPlay")
                    }
                    Button { select(.sleep) } label: {
                        HStack {
                            Label("sleep_title", systemImage: "moon")
                            Spacer()
                            SleepTimerStatus(state: player.sleepTimer).font(.caption).foregroundStyle(.secondary)
                        }.padding(12).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }.padding(8)
            }
            .frame(width: 310).frame(maxHeight: 530)
            .foregroundStyle(.primary)
            .presentationCompactAdaptation(.popover)
            .onDisappear { performPendingAction() }
        }
        .sheet(item: Binding(get: { destination == .sleep ? destination : nil },
                             set: { if $0 == nil { destination = nil } })) { _ in
            SleepTimerView()
        }
        // Artist and album open full screen, with a back button, like a pushed page.
        .fullScreenCover(item: Binding(get: { destination == .sleep ? nil : destination },
                                       set: { if $0 == nil { destination = nil } })) { destination in
            switch destination {
            case .sleep: EmptyView()
            case .artist:
                PlayerArtistDestination(song: song)
            case .album:
                if let album {
                    NavigationStack {
                        AlbumDetailView(album: album)
                            .playerDestinationBackButton { self.destination = nil }
                    }
                }
            }
        }
    }

    private var album: AlbumGroup? {
        guard let name = song.album, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let identity = LibraryAlbumDestination(name: name, artist: song.artist).identity
        return library.albumGroup(id: identity)
    }
    private func action(_ key: String, icon: String, _ action: Action, selected: Bool = false) -> some View {
        Button { select(action) } label: {
            HStack {
                Label(LocalizedStringKey(key), systemImage: icon)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.padding(12).frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(.plain)
    }
    private func select(_ action: Action) { pending = action; expanded = false }
    private func performPendingAction() {
        guard let pending else { return }
        self.pending = nil
        switch pending {
        case .flow: player.startEchoFlow(from: song)
        case .shuffle: player.toggleShuffle()
        case .playlist: addToPlaylist()
        case .lyrics: showLyrics()
        case .artist: destination = .artist
        case .album: destination = .album
        case .sleep: destination = .sleep
        }
    }
}

private struct PlayerArtistDestination: View {
    let song: Song
    @Environment(MusicLibraryManager.self) private var library
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let artists = ArtistCredits.navigationGroups(for: song, indexedGroups: library.artistGroupsByID)
        NavigationStack {
            Group {
                if artists.count == 1, let artist = artists.first { ArtistDetailView(artist: artist) }
                else {
                    List(artists) { artist in
                        NavigationLink { ArtistDetailView(artist: artist) } label: { Text(artist.name) }
                    }.navigationTitle("nowplaying_choose_artist")
                }
            }
            .playerDestinationBackButton { dismiss() }
        }
    }
}

private extension View {
    /// The back chevron of a page opened full screen from the player.
    func playerDestinationBackButton(_ close: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: close) {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                }
                .accessibilityLabel("action_close")
                .tint(.primary)
            }
        }
    }
}

struct SleepTimerStatus: View {
    let state: SleepTimerState
    var body: some View {
        if let deadline = state.deadline {
            Text(timerInterval: Date()...max(Date(), deadline), countsDown: true)
                .monospacedDigit().fixedSize()
        } else if state.songID != nil { Text("sleep_end_short") }
    }
}

/// A compact sheet that sits low on the screen, on the system's Liquid Glass,
/// with quick durations, a custom length and a live ring while a timer runs.
struct SleepTimerView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("EchoSleepTimerCustomMinutes") private var minutes = 25
    @State private var contentHeight: CGFloat = 470
    @State private var tick = 0
    private static let presets = [5, 10, 15, 20, 30, 45, 60, 90]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if player.sleepTimer.isActive { activeCard.transition(.blurReplace) }
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        presetGrid
                        customRow
                        endOfItemRow
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 16)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .animation(.snappy(duration: 0.28), value: player.sleepTimer.isActive)
        .sensoryFeedback(.selection, trigger: tick)
        // Only as tall as its content, so the sheet stays low with the player visible above it.
        // No background is set: the system gives a partial-height sheet its Liquid Glass.
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: player.sleepTimer.isActive ? "moon.zzz.fill" : "moon.stars.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.indigo.gradient)
                .symbolEffect(.bounce, value: player.sleepTimer.isActive)
                .frame(width: 50, height: 50)
                .glassEffect(.regular.tint(.indigo.opacity(0.25)), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("sleep_title").font(EchoDesign.sectionFont)
                Text("sleep_detail").font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .accessibilityLabel("action_close")
        }
    }

    /// The running timer: a ring that empties towards the deadline, the time left and when music stops.
    private var activeCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(.primary.opacity(0.1), lineWidth: 6)
                if player.sleepTimer.deadline != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Circle()
                            .trim(from: 0, to: player.sleepTimer.remainingFraction(at: context.date))
                            .stroke(Color.accentColor.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1), value: context.date)
                    }
                } else {
                    Circle().trim(from: 0, to: 1)
                        .stroke(Color.accentColor.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                }
                Image(systemName: "moon.fill").font(.headline).foregroundStyle(Color.accentColor)
            }
            .frame(width: 58, height: 58)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                SleepTimerStatus(state: player.sleepTimer)
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .contentTransition(.numericText(countsDown: true))
                if let deadline = player.sleepTimer.deadline {
                    Text("sleep_pauses_at \(deadline.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(player.isPodcast ? "sleep_end_episode" : "sleep_end_song")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(role: .destructive) {
                tick &+= 1
                withAnimation(.snappy(duration: 0.28)) { player.cancelSleepTimer() }
            } label: {
                Image(systemName: "stop.fill").font(.headline).frame(width: 34, height: 34)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle).tint(.red)
            .accessibilityLabel("sleep_cancel")
        }
        .padding(16)
        .glassEffect(.regular.tint(Color.accentColor.opacity(0.12)), in: .rect(cornerRadius: 26))
        .accessibilityElement(children: .combine)
    }

    private var presetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(Self.presets, id: \.self) { duration in
                let selected = player.sleepTimer.minutes == duration && player.sleepTimer.deadline != nil
                Button { start(duration) } label: {
                    VStack(spacing: 0) {
                        Text(duration, format: .number)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text("sleep_minutes_unit").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                    .contentShape(.rect(cornerRadius: 20))
                }
                .buttonStyle(.plain)
                .glassEffect(selected ? .regular.tint(Color.accentColor.opacity(0.3)).interactive()
                                      : .regular.interactive(), in: .rect(cornerRadius: 20))
                .accessibilityLabel(Text("sleep_minutes \(duration)"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// A custom length: minus, the value, plus and start, in one glass bar.
    private var customRow: some View {
        HStack(spacing: 6) {
            stepButton("minus", delta: -1).disabled(minutes <= 1)
            VStack(spacing: 0) {
                Text("sleep_minutes \(minutes)")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(minutes)))
                Text("sleep_custom").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
            stepButton("plus", delta: 1).disabled(minutes >= 720)
            Button { start(minutes) } label: {
                Label("sleep_start", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 4).frame(minHeight: 34)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(8)
        .glassEffect(.regular, in: .capsule)
    }

    private var endOfItemRow: some View {
        let active = player.sleepTimer.songID != nil
        return Button {
            tick &+= 1
            withAnimation(.snappy(duration: 0.28)) { player.sleepAtEndOfItem() }
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: player.isPodcast ? "mic.fill" : "music.note")
                    .font(.headline).foregroundStyle(Color.accentColor)
                    .frame(width: 30)
                Text(player.isPodcast ? "sleep_end_episode" : "sleep_end_song").font(.headline)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 54)
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
        .disabled(player.currentSong == nil)
        .opacity(player.currentSong == nil ? 0.5 : 1)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func stepButton(_ symbol: String, delta: Int) -> some View {
        Button { step(delta) } label: {
            Image(systemName: symbol).font(.headline).frame(width: 34, height: 34)
        }
        .buttonStyle(.glass).buttonBorderShape(.circle)
        .buttonRepeatBehavior(.enabled)
        .accessibilityHidden(true)
    }

    /// Steps of one minute up to ten, then five.
    private func step(_ direction: Int) {
        let next: Int
        if direction > 0 { next = minutes < 10 ? minutes + 1 : (minutes / 5 + 1) * 5 }
        else { next = minutes <= 10 ? minutes - 1 : ((minutes - 1) / 5) * 5 }
        withAnimation(.snappy(duration: 0.2)) { minutes = min(720, max(1, next)) }
        tick &+= 1
    }

    private func start(_ duration: Int) {
        tick &+= 1
        withAnimation(.snappy(duration: 0.28)) { player.startSleepTimer(minutes: duration) }
        dismiss()
    }
}
