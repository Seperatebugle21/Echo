import SwiftUI
import UIKit

struct HomeCardLayout {
    let width: CGFloat
    var song: CGFloat { min(180, max(96, (width - 64) / 3.15)) }
    var access: CGFloat { min(140, max(78, (width - 70) / 4)) }
    var discovery: CGFloat { min(340, max(240, (width - 40) * 0.82)) }
    var mix: CGFloat { min(240, max(156, (width - 52) / 2.12)) }
}

/// Echo's press feel: the card sinks under your finger and springs back with a
/// little life when you let go.
struct HomePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(
                reduceMotion ? nil : configuration.isPressed ? EchoMotion.snappy : EchoMotion.release,
                value: configuration.isPressed
            )
    }
}

struct HomeSectionTitle: View {
    let title: LocalizedStringKey
    var body: some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }
}

struct HomeSectionLink<Destination: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink { destination().toolbarVisibility(.visible, for: .navigationBar) } label: {
            HStack {
                HomeSectionTitle(title: title)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }.frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(HomePressStyle()).padding(.horizontal, 20)
    }
}

/// A scrim makes text readable over any real artwork; the page still uses Echo's theme.
struct HomeArtworkSurface: View {
    let song: Song?
    var accent = false
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.accentColor.opacity(accent ? 0.6 : 0.18)
                if let song {
                    SongArtworkView(song: song, cornerRadius: 0)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
                LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.8)],
                               startPoint: .top, endPoint: .bottom)
                if accent { Color.accentColor.opacity(0.18) }
            }.clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A compact library shortcut: small cover, title and count on frosted glass.
struct HomeQuickAccessCard: View {
    let title: LocalizedStringKey
    let symbol: String
    let count: Int
    let playlists: Bool
    let song: Song?
    var accent = false
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 52
    @ScaledMetric(relativeTo: .caption) private var badge: CGFloat = 20

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.accentColor.opacity(0.16)
                if let song {
                    SongArtworkView(song: song, cornerRadius: 0).frame(width: side, height: side)
                } else {
                    Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(alignment: .bottomTrailing) {
                if song != nil {
                    Image(systemName: symbol).font(.system(size: badge * 0.5, weight: .bold))
                        .foregroundStyle(accent ? Color.red : .black)
                        .frame(width: badge, height: badge).background(.white, in: .circle)
                        .offset(x: 4, y: 4)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(verbatim: String(format: EchoLocalization.string(playlists ? "libraryview_playlists_count" : "libraryview_songs_count"), count))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(7).padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.06)) }
        .contentShape(.rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

struct HomeSongRail: View {
    let songs: [Song]
    let width: CGFloat
    let play: (Song) -> Void
    let options: (Song) -> Void
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(songs) { song in
                    HomeSongTile(song: song, width: width, play: { play(song) }, options: { options(song) })
                        .echoRailItem()
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }.scrollIndicators(.hidden)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
    }
}

private struct HomeSongTile: View {
    let song: Song
    let width: CGFloat
    let play: () -> Void
    let options: () -> Void
    @Environment(AudioPlayerManager.self) private var player
    @Environment(MiniPlayerPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var source = HomeCoverGeometry()
    @State private var launchImage: UIImage?

    var body: some View {
        Button(action: launch) {
            VStack(alignment: .leading, spacing: 5) {
                SongArtworkView(song: song, cornerRadius: 10).frame(width: width, height: width)
                    .homeCoverShadow()
                    .accessibilityHidden(true)
                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: width, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(HomePressStyle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { source.frame = $0 }
        .task(id: SongArtworkKey(song, pixels: 500)) {
            let image = await SongArtworkLoader.image(for: song, key: SongArtworkKey(song, pixels: 500))
            guard !Task.isCancelled else { return }
            launchImage = image
        }
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in options() })
        .accessibilityLabel(Text("\(song.title), \(song.artist)"))
        .accessibilityHint("home_song_options_hint")
        .accessibilityAction(named: Text("home_song_options")) { options() }
    }

    private func launch() {
        if player.currentSong == nil && !reduceMotion && source.frame.width > 0 {
            presentation.entranceFrame = CGRect(origin: source.frame.origin, size: CGSize(width: width, height: width))
            presentation.entranceImage = launchImage
            presentation.entranceSong = song
        }
        play()
        if player.currentSong?.id != song.id {
            presentation.entranceSong = nil
            presentation.entranceImage = nil
        }
    }
}

private final class HomeCoverGeometry { var frame: CGRect = .zero }

struct HomePersonalMix: Identifiable {
    enum Kind: String, CaseIterable {
        case daily, similar, rediscover
        var title: LocalizedStringKey { LocalizedStringKey("home_mix_" + rawValue) }
        var description: LocalizedStringKey { LocalizedStringKey("home_mix_" + rawValue + "_detail") }
    }
    let kind: Kind
    let songs: [Song]
    var id: Kind { kind }
}

struct HomeForYouSection: View {
    let mixes: [HomePersonalMix]
    let width: CGFloat
    let play: (Song, [Song]) -> Void
    var zoom: Namespace.ID? = nil
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 180
    @State private var playbackFeedback = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionTitle(title: "home_for_you").padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(mixes) { mix in
                        ZStack(alignment: .topLeading) {
                            NavigationLink {
                                HomeMixCollectionView(kind: mix.kind)
                                    .toolbarVisibility(.visible, for: .navigationBar)
                                    .echoZoomDestination("home-mix-" + mix.kind.rawValue, in: zoom)
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    Spacer(minLength: 50)
                                    Text(mix.kind.title).font(.title3.bold()).lineLimit(2)
                                    Text(mix.kind.description).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(3)
                                }
                                .foregroundStyle(.white).padding(14)
                                .frame(width: width, height: height, alignment: .bottomLeading)
                                .background { HomeArtworkSurface(song: mix.songs.first) }
                                .clipShape(.rect(cornerRadius: 18))
                                .contentShape(.rect(cornerRadius: 18))
                                .echoZoomSource("home-mix-" + mix.kind.rawValue, in: zoom)
                                .homeCoverShadow()
                            }.buttonStyle(HomePressStyle())
                            Button {
                                if let first = mix.songs.first { play(first, mix.songs); playbackFeedback += 1 }
                            } label: {
                                Image(systemName: "play.fill").font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.black).frame(width: 44, height: 44).background(.white, in: .circle)
                            }.buttonStyle(HomePressStyle()).padding(14)
                                .accessibilityLabel(Text("home_play_mix \(Text(mix.kind.title))"))
                        }
                        .echoRailItem()
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 8)
            }.scrollIndicators(.hidden)
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollClipDisabled()
                .scrollTargetBehavior(.viewAligned)
        }.sensoryFeedback(.selection, trigger: playbackFeedback)
    }
}

/// Resolve session IDs again so deleted tracks cannot linger in an open collection.
private struct HomeMixCollectionView: View {
    let kind: HomePersonalMix.Kind
    @Environment(MusicLibraryManager.self) private var library
    @Environment(AudioPlayerManager.self) private var player
    @State private var selectedSong: Song?
    private var songs: [Song] {
        let available = library.songs.filter {
            $0.podcastEpisodeID == nil && HomeFileCheck.exists($0, library: library)
        }
        let mixes = HomeSessionManager.shared.mixes(songs: available, favoriteSongIDs: library.favoriteSongIDs,
                                                   recommendationManager: .shared)
        let index = HomePersonalMix.Kind.allCases.firstIndex(of: kind) ?? 0
        return mixes[index]
    }
    var body: some View {
        List {
            if let first = songs.first {
                Button { play(first) } label: { Label("action_play_now", systemImage: "play.fill") }
                    .foregroundStyle(Color.accentColor)
            }
            ForEach(songs) { song in
                HStack {
                    Button { play(song) } label: { LibrarySongRow(song: song) }.buttonStyle(.plain)
                    Button { selectedSong = song } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("home_song_options")
                }
            }
        }.echoBackground().navigationTitle(kind.title)
            .sheet(item: $selectedSong) { SongOptionsView(song: $0) }
            .sheet(item: Bindable(library).songToAddToPlaylist) { PlaylistPickerView(songs: [$0]) }
            .sheet(isPresented: Bindable(library).showEditSheet) {
                if let song = library.editingSong { EditSongView(song: song) }
            }
    }
    private func play(_ song: Song) {
        guard let url = library.getURL(for: song) else { return }
        player.lastPlaybackDirection = .fade
        player.play(song: song, url: url, queue: songs)
        player.allSongs = library.songs
        player.fillAutoNext(from: library.songs)
    }
}

/// Home-only artwork depth; shared artwork components elsewhere remain unchanged.
private struct HomeCoverShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.1), radius: 8, x: 0, y: 4)
    }
}

extension View {
    func homeCoverShadow() -> some View { modifier(HomeCoverShadow()) }
}
