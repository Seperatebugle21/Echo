import SwiftUI

struct HomeView: View {
    @Environment(MusicLibraryManager.self) private var library
    @Environment(AudioPlayerManager.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HomeConfiguration.storageKey) private var storedLayout = ""
    @AppStorage(HomeFilter.storageKey) private var filterRaw = HomeFilter.all.rawValue
    @State private var picks: [Song] = []
    @State private var recent: [Song] = []
    @State private var added: [Song] = []
    @State private var favorites: [Song] = []
    @State private var localSongs: [Song] = []
    @State private var mixes: [HomePersonalMix] = []
    @State private var artistIDs: [String] = []
    @State private var showSettings = false
    @State private var showSearch = false
    @State private var showOnline = false
    @State private var selectedSong: Song?
    @State private var optionsFeedback = 0
    @State private var podcastRecommendations = PodcastRecommendationsModel()
    /// The pending rebuild of Home's lists; a newer change replaces it.
    @State private var prepareTask: Task<Void, Never>?
    /// The library revisions the lists were last built from, so returning to Home
    /// does not rebuild them when nothing changed.
    @State private var preparedRevision: HomePreparedRevision?
    @Namespace private var zoom
    /// Written while scrolling; only the small motion views read it, so Home's body is never rebuilt per frame.
    @State private var scroll = HomeScrollState()
    private let smartModel = HomeSmartSectionsModel.shared
    private let session = HomeSessionManager.shared
    private let recommendations = RecommendationManager.shared

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let layout = HomeCardLayout(width: geometry.size.width)
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        VStack(alignment: .leading, spacing: 16) {
                            header
                            HomeFilterBar(selection: filter)
                        }.echoReveal(0)
                        ForEach(Array(visibleSections.enumerated()), id: \.element.id) { index, section in
                            homeSection(section, layout: layout)
                                .echoReveal(index + 1)
                                .echoScrollSection()
                                .transition(.opacity.combined(with: .offset(y: 16)))
                        }
                    }
                    // The compact bar below adds 44 points on top; this keeps the header where it was.
                    .padding(.top, -36)
                    // The playing song's colors wash over the top of Home and scroll away with it.
                    .background(alignment: .top) {
                        HomeGlowMotion(scroll: scroll) { EchoAmbientGlow(height: 520) }.offset(y: -260)
                    }
                    // ContentView already reserves the live MiniPlayer and tab safe areas.
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scroll.offset = offset
                }
                // iOS's own soft edge blur under the compact title: a light blur, no white.
                .scrollEdgeEffectStyle(.soft, for: .top)
                .safeAreaBar(edge: .top) { HomeCompactBar(scroll: scroll) }
                .echoBackground()
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showSearch) { SearchView() }
            .fullScreenCover(isPresented: $showOnline) { EchoOnlineView() }
            .sheet(item: $selectedSong) { SongOptionsView(song: $0) }
            .sheet(item: Bindable(library).songToAddToPlaylist) { PlaylistPickerView(songs: [$0]) }
            .sheet(isPresented: Bindable(library).showEditSheet) {
                if let song = library.editingSong { EditSongView(song: song) }
            }
            // Smart sections and stations follow the songs themselves, not each new play date.
            .task(id: library.contentRevision) { await smartModel.prepare(library: library); await smartModel.updateListening() }
            .task(id: library.favoriteRevision) { await smartModel.prepare(library: library) }
            .task(id: recommendations.revision) { await smartModel.updateListening() }
            .task(id: recommendations.revision) { await smartModel.updateTaste(library: library) }
            .onAppear { if let migrated = HomeConfiguration.migrated(storedLayout) { storedLayout = migrated } }
            .onChange(of: player.playbackErrorKey) { if let key = player.playbackErrorKey { smartModel.reportPlaybackError(key) } }
            .alert("smart_playback_error", isPresented: Binding(get: { smartModel.errorKey != nil }, set: { if !$0 { smartModel.dismissError() } })) {
                Button("action_close") { smartModel.dismissError() }
            } message: { Text(LocalizedStringKey(smartModel.errorKey ?? "smart_file_unavailable")) }
            .task(id: podcastRecommendations.taskID) { await podcastRecommendations.load() }
            .onAppear { schedulePrepare(onlyIfChanged: true) }
            // Play dates change with every song: the rebuild waits until the song-change
            // animation has started and runs its sorting off the main thread.
            .onChange(of: library.songRevision) { schedulePrepare() }
            .onChange(of: library.favoriteRevision) { schedulePrepare() }
            // The artist index is rebuilt in the background after the library changes.
            .onChange(of: library.isLoadingArtists) { if !library.isLoadingArtists { prepareArtists() } }
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    schedulePrepare()
                    podcastRecommendations.refreshIfStale()
                    Task { await smartModel.prepare(library: library); await smartModel.updateListening() }
                }
            }
            .sensoryFeedback(.selection, trigger: optionsFeedback)
        }
    }

    private var filter: Binding<HomeFilter> {
        Binding(get: { HomeFilter(rawValue: filterRaw) ?? .all }, set: { filterRaw = $0.rawValue })
    }

    private var visibleSections: [HomeSection] {
        let current = HomeFilter(rawValue: filterRaw) ?? .all
        return HomeLayoutMemo.sections(storedLayout).filter { current.includes($0) }
    }

    @ViewBuilder
    private func homeSection(_ section: HomeSection, layout: HomeCardLayout) -> some View {
        switch section {
        case .nowPlaying:
            HomeNowPlayingSpotlight(fallback: recent.first ?? added.first, queue: localSongs)
                .padding(.horizontal, 20)
        case .quickAccess: quickAccess(layout: layout)
        case .quickPicks:
            if !picks.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HomeSectionTitle(title: "home_quick_picks").padding(.horizontal, 20)
                    songRail(picks, width: layout.song)
                }
            }
        case .forYou:
            if !mixes.isEmpty { HomeForYouSection(mixes: mixes, width: layout.mix, play: play, zoom: zoom) }
        case .recentlyPlayed:
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HomeSectionLink(title: "homeview_recent_played") { RecentPlayedView() }
                    songRail(Array(recent.prefix(12)), width: layout.song)
                }
            }
        case .artists:
            if !artistIDs.isEmpty { artistSection(width: layout.song) }
        case .recentlyAdded:
            if !added.isEmpty {
                let newest = Array(added.prefix(4))
                VStack(alignment: .leading, spacing: 6) {
                    HomeSectionLink(title: "homeview_recent_added") { RecentAddedView() }
                    HomeSongList(songs: newest, detail: { song in
                        song.dateAdded.formatted(Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated, locale: EchoLanguage.current.locale))
                    }, play: { play($0, Array(added.prefix(50))) }, options: showOptions)
                }
            }
        case .topWeek:
            HomeTopWeekSection(play: play, options: showOptions)
        case .discovery:
            HomeDiscoverySection(recommendations: podcastRecommendations.shows, playSong: play, width: layout.discovery)
        case .albums: HomeLocalAlbumSection(coverWidth: layout.song, zoom: zoom)
        case .favorites:
            if !favorites.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HomeSectionLink(title: "homeview_favorites") { FavoritesView() }
                    songRail(Array(favorites.prefix(12)), width: layout.song)
                }
            }
        case .podcasts:
            PodcastRecommendationsSection(
                shows: podcastRecommendations.shows, loading: podcastRecommendations.loading,
                failed: podcastRecommendations.failed, retry: { podcastRecommendations.retry += 1 }
            )
        case .onlineAlbums: HomeOnlineAlbumSection(coverWidth: layout.song)
        case .playlists:
            homeLibraryShortcut(title: "libraryview_playlists", symbol: "music.note.list") { PlaylistsView() }
        case .favoriteAlbums:
            homeLibraryShortcut(title: "library_favorite_albums", symbol: "heart.fill") { FavoriteAlbumsView() }
        default:
            HomeSmartSections(coverWidth: layout.song, selectedSection: section, zoom: zoom)
        }
    }

    private func homeLibraryShortcut<Destination: View>(title: LocalizedStringKey, symbol: String,
                                                       @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink { destination().toolbarVisibility(.visible, for: .navigationBar) } label: {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(minHeight: 44).smartCard()
        }.buttonStyle(HomePressStyle()).padding(.horizontal, 20)
    }

    private var header: some View {
        // The greeting sits in the top corner, centered on the row of buttons beside it.
        HStack(alignment: .center, spacing: 8) {
            // The title grows from the left edge and the buttons from the right edge,
            // so pulling Home down never pushes anything off screen.
            HomeHeaderMotion(scroll: scroll, anchor: .leading) {
                TimelineView(.everyMinute) { context in
                    Text(LocalizedStringKey(HomeGreeting.key(for: context.date)))
                        .font(.largeTitle.weight(.heavy))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.opacity)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            Spacer(minLength: 4)
            HomeHeaderMotion(scroll: scroll, anchor: .trailing) {
                HStack(spacing: 8) {
                    headerButton("person.2", label: "online_title") { showOnline = true }
                        .overlay(alignment: .topTrailing) {
                            if EchoOnline.shared.badgeCount > 0 {
                                Circle().fill(.red).frame(width: 10, height: 10).offset(x: -3, y: 3).allowsHitTesting(false)
                            }
                        }
                    headerButton("magnifyingglass", label: "tab_search") { showSearch = true }
                    headerButton("gearshape", label: "tab_settings") { showSettings = true }
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, 20)
    }

    private func headerButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 40, height: 40)
                .background(.thinMaterial, in: .circle)
                .overlay { Circle().strokeBorder(.primary.opacity(0.06)) }
                .contentShape(.circle)
        }.buttonStyle(HomePressStyle()).accessibilityLabel(label)
            .accessibilityIdentifier(symbol == "gearshape" ? "home-settings" : symbol == "person.2" ? "home-online" : "home-search")
    }

    private func quickAccess(layout: HomeCardLayout) -> some View {
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        let playlists = library.playlists.filter { !$0.songIDs.isEmpty }.prefix(2)
        return LazyVGrid(columns: columns, spacing: 8) {
            NavigationLink { FavoritesView().toolbarVisibility(.visible, for: .navigationBar).echoZoomDestination("home-fav", in: zoom) } label: {
                HomeShortcutTile(title: Text("libraryview_favorites"), symbol: "heart.fill", song: nil, accent: true)
                    .echoZoomSource("home-fav", in: zoom)
            }
            NavigationLink { RecentPlayedView().toolbarVisibility(.visible, for: .navigationBar).echoZoomDestination("home-recent", in: zoom) } label: {
                HomeShortcutTile(title: Text("home_recent"), symbol: "clock", song: recent.first)
                    .echoZoomSource("home-recent", in: zoom)
            }
            NavigationLink { SongsView().toolbarVisibility(.visible, for: .navigationBar).echoZoomDestination("home-songs", in: zoom) } label: {
                HomeShortcutTile(title: Text("tab_songs"), symbol: "music.note", song: added.first)
                    .echoZoomSource("home-songs", in: zoom)
            }
            NavigationLink { PlaylistsView().toolbarVisibility(.visible, for: .navigationBar).echoZoomDestination("home-playlists", in: zoom) } label: {
                HomeShortcutTile(title: Text("libraryview_playlists"), symbol: "music.note.list", song: playlistArtworkSong)
                    .echoZoomSource("home-playlists", in: zoom)
            }
            ForEach(Array(playlists)) { playlist in
                NavigationLink {
                    PlaylistDetailView(playlist: playlist).toolbarVisibility(.visible, for: .navigationBar)
                        .echoZoomDestination("home-playlist-\(playlist.id)", in: zoom)
                } label: {
                    HomeShortcutTile(title: Text(verbatim: playlist.displayName()), symbol: "music.note.list",
                                     song: firstSong(of: playlist))
                        .echoZoomSource("home-playlist-\(playlist.id)", in: zoom)
                }
            }
        }
        .buttonStyle(HomePressStyle())
        .padding(.horizontal, 20)
    }

    private var playlistArtworkSong: Song? {
        guard let playlist = library.playlists.first else { return nil }
        return firstSong(of: playlist)
    }

    /// The first song of a playlist without building the whole list.
    private func firstSong(of playlist: Playlist) -> Song? {
        if playlist.smartDefinition != nil { return library.songs(in: playlist).first }
        return playlist.songIDs.lazy.compactMap { library.song(withID: $0) }.first
    }

    private func songRail(_ songs: [Song], width: CGFloat) -> some View {
        HomeSongRail(songs: songs, width: width, play: { play($0, songs) }, options: showOptions)
    }

    private func showOptions(_ song: Song) {
        optionsFeedback += 1
        selectedSong = song
    }

    private func artistSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionLink(title: "home_favorite_artists") { ArtistsView() }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(artistIDs, id: \.self) { id in
                        if let artist = library.artistGroupsByID[id] {
                            NavigationLink {
                                ArtistDetailView(artist: artist).toolbarVisibility(.visible, for: .navigationBar)
                                    .echoZoomDestination("home-artist-" + id, in: zoom)
                            } label: {
                                VStack(spacing: 7) {
                                    ArtistArtworkView(songs: artist.songs).frame(width: width, height: width)
                                        .clipShape(.circle)
                                        .echoZoomSource("home-artist-" + id, in: zoom)
                                        .homeCoverShadow().accessibilityHidden(true)
                                    Text(artist.name).font(.subheadline.weight(.medium)).lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }.frame(width: width)
                            }.buttonStyle(HomePressStyle())
                                .echoRailItem()
                        }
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

    private func schedulePrepare(onlyIfChanged: Bool = false) {
        let revision = HomePreparedRevision(songs: library.songRevision, favorites: library.favoriteRevision)
        if onlyIfChanged, revision == preparedRevision { return }
        prepareTask?.cancel()
        // The very first build is immediate, so Home never opens empty.
        let first = preparedRevision == nil
        prepareTask = Task { @MainActor in
            if !first {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            await prepare(revision: revision, synchronously: first)
        }
    }

    private func prepare(revision: HomePreparedRevision, synchronously: Bool) async {
        // getURL builds a path; check the file to exclude missing/download-in-progress tracks.
        // Files only need checking once: a play date or other metadata change would
        // otherwise check every song on disk while a song-change animation runs.
        let local = library.songs.filter {
            $0.podcastEpisodeID == nil && HomeFileCheck.exists($0, library: library)
        }
        let lists: HomeSongLists
        if synchronously {
            lists = HomeSongLists(local)
        } else {
            lists = await Task.detached(priority: .userInitiated) { HomeSongLists(local) }.value
            guard !Task.isCancelled else { return }
        }
        let interval = EchoPerformance.begin("Home prepare")
        defer { EchoPerformance.end(interval) }
        let localIDs = Set(local.map(\.id))
        localSongs = local
        favorites = library.favoriteSongs.filter { localIDs.contains($0.id) }
        if recent != lists.recent { recent = lists.recent }
        if added != lists.added { added = lists.added }
        session.prepareIfNeeded(songs: local, favorites: favorites, favoriteSongIDs: library.favoriteSongIDs,
                                recommendationManager: recommendations)
        picks = session.recommendedSongs ?? []
        let selections = session.mixes(songs: local, favoriteSongIDs: library.favoriteSongIDs,
                                       recommendationManager: recommendations)
        mixes = zip(HomePersonalMix.Kind.allCases, selections).compactMap { kind, songs in
            songs.isEmpty ? nil : HomePersonalMix(kind: kind, songs: songs)
        }
        preparedRevision = revision
        prepareArtists()
    }

    private func prepareArtists() {
        let favoriteIDs = Set(library.favoriteSongIDs)
        let available = Set(localSongs.map(\.id))
        let playCounts = recommendations.learningData.mapValues(\.playCount)
        let groups = library.artistGroups
        Task { @MainActor in
            let ranked = await Task.detached(priority: .userInitiated) {
                HomeSongLists.rankArtists(groups, available: available, favorites: favoriteIDs, playCounts: playCounts)
            }.value
            if artistIDs != ranked { artistIDs = ranked }
        }
    }

    private func play(_ song: Song, _ queue: [Song]) {
        guard let current = library.song(withID: song.id), let url = library.getURL(for: current) else { return }
        player.lastPlaybackDirection = .fade
        player.play(song: current, url: url, queue: queue)
        player.allSongs = library.songs
        player.fillAutoNext(from: library.songs)
    }
}

@Observable
final class HomeScrollState {
    var offset: CGFloat = 0
}

/// The title stretches when Home is pulled down, and drifts and fades as it scrolls away.
private struct HomeHeaderMotion<Content: View>: View {
    let scroll: HomeScrollState
    let anchor: UnitPoint
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let y = reduceMotion ? 0 : scroll.offset
        content
            .scaleEffect(y < 0 ? 1 + min(0.14, -y / 500) : 1, anchor: anchor)
            .offset(y: y > 0 ? y * 0.3 : 0)
            .opacity(y > 0 ? max(0, 1 - y / 140) : 1)
    }
}

/// The song's color wash moves slower than the page and stretches on overscroll.
private struct HomeGlowMotion<Content: View>: View {
    let scroll: HomeScrollState
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let y = reduceMotion ? 0 : scroll.offset
        content
            .scaleEffect(y < 0 ? 1 + min(0.5, -y / 320) : 1, anchor: .top)
            .offset(y: y > 0 ? y * 0.45 : y)
    }
}

/// A compact title on frosted glass fades in once the large title has scrolled away.
private struct HomeCompactBar: View {
    let scroll: HomeScrollState

    var body: some View {
        let progress = min(1, max(0, (scroll.offset - 70) / 50))
        Text("homeview_title")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .offset(y: 8 * (1 - progress))
            .opacity(progress)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Remembers which song files exist; only songs not seen before touch the disk.
@MainActor
enum HomeFileCheck {
    /// Song → the file name that was found for it (a new file is checked again).
    private static var present: [UUID: String] = [:]

    static func exists(_ song: Song, library: MusicLibraryManager) -> Bool {
        if present[song.id] == song.fileName { return true }
        guard let url = library.getURL(for: song), FileManager.default.fileExists(atPath: url.path) else { return false }
        present[song.id] = song.fileName
        return true
    }
}

struct HomePreparedRevision: Equatable {
    let songs: UInt64
    let favorites: UInt64
}

/// Home's sorted lists, built off the main thread. Only the first 50 of each are
/// kept: Home shows at most a rail of 12 and plays from the newest 50.
struct HomeSongLists: Sendable {
    let recent: [Song]
    let added: [Song]

    init(_ songs: [Song]) {
        recent = Array(songs.filter { $0.lastPlayed != nil }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
            .prefix(50))
        added = Array(songs.sorted { $0.dateAdded > $1.dateAdded }.prefix(50))
    }

    /// The twelve artists played and favorited most, among those with a song on this device.
    static func rankArtists(_ groups: [ArtistGroup], available: Set<UUID>, favorites: Set<UUID>,
                            playCounts: [UUID: Int]) -> [String] {
        let scored = groups.compactMap { artist -> (id: String, name: String, score: Int)? in
            guard artist.songs.contains(where: { available.contains($0.id) }) else { return nil }
            let score = artist.songs.reduce(0) { $0 + playCounts[$1.id, default: 0] + (favorites.contains($1.id) ? 6 : 0) }
            return (artist.id, artist.name, score)
        }
        return scored.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending : lhs.score > rhs.score
        }.prefix(12).map(\.id)
    }
}

/// The Home layout is stored as JSON; it is decoded once per change, not on every redraw.
@MainActor
enum HomeLayoutMemo {
    private static var last: (stored: String, sections: [HomeSection])?

    static func sections(_ stored: String) -> [HomeSection] {
        if let last, last.stored == stored { return last.sections }
        let sections = HomeConfiguration.decode(stored).sections
        last = (stored, sections)
        return sections
    }
}
