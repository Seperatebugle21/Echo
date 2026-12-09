import SwiftUI
import Observation
import UIKit

struct ContentView: View {
    @AppStorage(AISettingsStore.enabledKey) private var intelligenceEnabled = false
    @State private var miniPlayerHidden = false
    private let router = AppRouter.shared
    @State private var routedSheet: RoutedSheet?
    @State private var routedPodcast: PodcastShow?
    @State private var routedTab: AppTab = .home
    private enum RoutedSheet: String, Identifiable {
        case fetch, podcast, tab
        var id: String { rawValue }
    }
    @State private var selectedTab = TabBarConfiguration.load().startTab
    @State private var podcastSearchResetID = 0
    @AppStorage(TabBarConfiguration.storageKey) private var storedTabs = ""
    @State private var showTabSettings = false
    private var tabConfiguration: TabBarConfiguration { .decode(storedTabs) }
    @State private var presentation = MiniPlayerPresentation()
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TabView(selection: tabSelection) {

            ForEach(tabConfiguration.tabs) { tab in
                Tab(value: tab) {
                    tabContent(tab)
                        .modifier(MiniPlayerDockModifier(
                            isMinimized: $miniPlayerHidden, isActive: selectedTab == tab
                        ))
                } label: {
                    Label(tab.title, systemImage: tab.symbol)
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .accessibilityHidden(presentation.isVisible)
        .allowsHitTesting(!presentation.capturesTouches)
        .overlay {
            GeometryReader { safeGeometry in
                GeometryReader { fullGeometry in
                    ZStack(alignment: .topLeading) {
                        // One persistent player; tabs only report its reserved space.
                        let slot = presentation.dockSlotFrame
                        let dockReady = audioPlayer.currentSong != nil && slot.width > 0
                        let coverEntrance = !reduceMotion && presentation.entranceSong?.id == audioPlayer.currentSong?.id
                            && presentation.entranceSong != nil
                        ResizableMiniPlayerDock(
                            isMinimized: $miniPlayerHidden, isActive: true
                        )
                        .opacity(dockReady && !coverEntrance ? 1 : 0)
                        .offset(y: dockReady || reduceMotion ? 0 : 20)
                        .animation(
                            coverEntrance ? nil : reduceMotion ? .easeOut(duration: 0.15)
                                : .spring(response: 0.38, dampingFraction: 0.88),
                            value: dockReady
                        )
                        .frame(width: max(68, slot.width - 16), height: 64)
                        .offset(
                            x: slot.minX - fullGeometry.frame(in: .global).minX + 8,
                            y: slot.minY - fullGeometry.frame(in: .global).minY
                        )
                        // Keep the finger that started an opening drag attached until release.
                        .allowsHitTesting(dockReady && !coverEntrance
                            && (!presentation.capturesTouches || presentation.isTrackingOpening))
                        .accessibilityHidden(presentation.isVisible)

                        if dockReady && coverEntrance, let song = presentation.entranceSong {
                            CoverToMiniPlayerEntrance(
                                song: song,
                                image: presentation.entranceImage,
                                source: presentation.entranceFrame,
                                destination: CGRect(x: slot.minX + 16, y: slot.minY + 12,
                                                    width: max(52, slot.width - 32), height: 52),
                                container: fullGeometry.frame(in: .global),
                                completion: {
                                    guard presentation.entranceSong?.id == song.id else { return }
                                    presentation.entranceSong = nil
                                    presentation.entranceImage = nil
                                }
                            )
                            .id(song.id)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }

                        // Above the dock: new touches cannot reach its hidden controls,
                        // while an already-started opening drag can finish normally.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { }
                            .allowsHitTesting(presentation.capturesTouches)

                        if audioPlayer.currentSong != nil {
                            ExpandedPlayerSurface(
                                presentation: presentation,
                                bounds: fullGeometry.frame(in: .global),
                                safeInsets: safeGeometry.safeAreaInsets
                            )
                            .opacity(presentation.isVisible ? 1 : 0)
                            .allowsHitTesting(presentation.capturesTouches)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        presentation.containerFrame = frame
                    }
                }
                .ignoresSafeArea()
            }
        }
        // Settings > Developer > measure hitches: a small live counter.
        .overlay(alignment: .topLeading) {
            EchoHitchBadge().padding(.leading, 18).padding(.top, 2)
        }
        // Keep customization reachable even if Home, Search and Settings are removed.
        .overlay(alignment: .topTrailing) {
            if !tabConfiguration.tabs.contains(where: { [.home, .search, .settings].contains($0) }) {
                Button {
                    showTabSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .padding(.trailing)
                .accessibilityLabel("contentview_settings")
                .opacity(presentation.isVisible ? 0 : 1)
                .allowsHitTesting(!presentation.capturesTouches)
            }
        }
        .sheet(isPresented: $showTabSettings) { SettingsView() }
        // Opened by the Echo Link QR code on Echo for Windows.
        .sheet(isPresented: Binding(
            get: { EchoLink.shared.showSheet },
            set: { EchoLink.shared.showSheet = $0 }
        )) {
            NavigationStack { EchoLinkView() }
        }
        .onChange(of: storedTabs) {
            if !tabConfiguration.tabs.contains(selectedTab) {
                selectedTab = tabConfiguration.startTab
            }
        }
        .environment(presentation)
        .sheet(item: $routedSheet) { item in
            switch item {
            case .fetch: FetchView()
            case .tab: tabContent(routedTab)
            case .podcast:
                if let routedPodcast { NavigationStack { PodcastDetailView(show: routedPodcast) } }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { intelligenceEnabled && router.showIntelligence },
            set: { router.showIntelligence = $0 }
        ), onDismiss: {
            if let destination = router.intelligenceDestination {
                router.intelligenceDestination = nil
                router.open(.tab(destination))
            }
        }) { EchoIntelligenceView() }
        .onChange(of: intelligenceEnabled) { if !intelligenceEnabled { router.showIntelligence = false } }
        .onChange(of: router.revision) { consumeRoute() }
        .onAppear { consumeRoute() }
        .alert("podcasts_error_title", isPresented: Binding(
            get: { PodcastStore.shared.errorKey != nil },
            set: { if !$0 { PodcastStore.shared.errorKey = nil } }
        )) {
            Button("podcasts_ok", role: .cancel) { PodcastStore.shared.errorKey = nil }
        } message: {
            Text(LocalizedStringKey(PodcastStore.shared.errorKey ?? "podcasts_playback_error"))
        }
        // "Colors from the cover" also works before anything plays, using the last song.
        .task(id: "\(EchoTheme.shared.usesArtworkColors)-\(audioPlayer.currentSong == nil ? MusicLibraryManager.shared.songRevision : 0)") {
            audioPlayer.updateThemeArtwork()
        }
        .onChange(of: audioPlayer.currentSong?.id) {
            if audioPlayer.currentSong == nil { presentation.reset() }
            if presentation.entranceSong?.id != audioPlayer.currentSong?.id {
                presentation.entranceSong = nil
                presentation.entranceImage = nil
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active {
                presentation.cancelInteraction()
                presentation.entranceSong = nil
                presentation.entranceImage = nil
            }
        }
    }
}

private extension ContentView {
    func consumeRoute() {
        guard let route = router.pending else { return }
        router.pending = nil
        showTabSettings = false
        switch route {
        case .tab(let tab):
            if tabConfiguration.tabs.contains(tab) { selectedTab = tab }
            else { routedTab = tab; routedSheet = .tab }
        case .fetch:
            if tabConfiguration.tabs.contains(.fetch) { selectedTab = .fetch }
            else { routedSheet = .fetch }
        case .podcast(let show):
            routedPodcast = show
            if tabConfiguration.tabs.contains(.podcasts) {
                selectedTab = .podcasts
                NotificationCenter.default.post(name: .echoOpenPodcast, object: show)
            } else { routedSheet = .podcast }
        }
    }

    var tabSelection: Binding<AppTab> {
        Binding(
            get: { selectedTab },
            set: { tab in
                if tab == .podcasts && selectedTab == .podcasts {
                    podcastSearchResetID += 1
                }
                selectedTab = tab
            }
        )
    }

    @ViewBuilder
    func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .home: HomeView()
        case .podcasts: PodcastsView(resetSearchID: podcastSearchResetID, routedShow: $routedPodcast)
        case .library: LibraryView()
        case .fetch: FetchView()
        case .search: SearchView()
        case .settings: SettingsView()
        case .playlists: NavigationStack { PlaylistsView() }
        case .favorites: NavigationStack { FavoritesView() }
        case .songs: NavigationStack { SongsView() }
        }
    }
}
// Attach to each tab's content: its bottom safe area ends ABOVE the tab bar.
// A custom glass surface can shrink in width; the system accessory cannot.
private struct MiniPlayerDockModifier: ViewModifier {
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(MiniPlayerPresentation.self) private var presentation
    @Binding var isMinimized: Bool
    let isActive: Bool
    @State private var slotFrame: CGRect = .zero

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if audioPlayer.currentSong != nil {
                Color.clear
                    .frame(height: 70)
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        slotFrame = frame
                        if isActive && frame.width > 0 {
                            presentation.dockSlotFrame = frame
                        }
                    }
                    .onChange(of: isActive) {
                        if isActive && slotFrame.width > 0 {
                            presentation.dockSlotFrame = slotFrame
                        }
                    }
            }
        }
        // Keep the reserved dock slot above the tab bar when search gains focus.
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

private struct ResizableMiniPlayerDock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MiniPlayerPresentation.self) private var presentation
    @Binding var isMinimized: Bool
    let isActive: Bool
    @State private var lastFrame: CGRect = .zero

    var body: some View {
        GeometryReader { geometry in
            let expandedWidth = max(52, geometry.size.width - 16)
            let width = isMinimized ? 52 : expandedWidth

            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .trailing) {
                    MiniPlayer { isMinimized = true }
                        .frame(width: expandedWidth, height: 52)
                        .opacity(isMinimized ? 0 : 1)
                        .allowsHitTesting(!isMinimized)
                        .accessibilityHidden(isMinimized)

                    Button { isMinimized = false } label: {
                        MiniPlayerEqualizer()
                            .scaleEffect(0.8)
                            .frame(width: 52, height: 52)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("miniplayer_open")
                    .opacity(isMinimized ? 1 : 0)
                    .scaleEffect(isMinimized ? 1 : 0.65)
                    .allowsHitTesting(isMinimized)
                    .accessibilityHidden(!isMinimized)
                }
                .frame(width: width, height: 52, alignment: .trailing)
                .clipShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    lastFrame = frame
                    if isActive && !isMinimized && !presentation.isVisible {
                        presentation.dockFrame = frame
                    }
                }
                .onChange(of: isActive) {
                    if isActive && !isMinimized {
                        presentation.dockFrame = lastFrame
                    }
                }
                .offset(x: -8, y: 12)
                .opacity(presentation.isVisible ? 0 : 1)
                .allowsHitTesting(true)

                MiniPlayerTouchHalo(
                    isMinimized: isMinimized,
                    onRestore: { isMinimized = false },
                    onMinimize: { isMinimized = true }
                )
                .frame(width: width + 16, height: 64)
                .allowsHitTesting(!presentation.isExpanded)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .animation(
                reduceMotion ? .linear(duration: 0.12)
                    : .spring(response: 0.42, dampingFraction: 0.86),
                value: isMinimized
            )
        }
        .frame(height: 64)
    }
}

// MARK: - Mini Player Equalizer

struct MiniPlayerEqualizer: View {

    @Environment(
        AudioPlayerManager.self
    )
    private var audioPlayer


    var body: some View {

        HStack(
            alignment: .center,
            spacing: 4
        ) {

            RandomBar(
                isPlaying:
                    audioPlayer.isPlaying,
                minHeight: 5,
                maxHeight: 25
            )

            RandomBar(
                isPlaying:
                    audioPlayer.isPlaying,
                minHeight: 7,
                maxHeight: 18
            )

            RandomBar(
                isPlaying:
                    audioPlayer.isPlaying,
                minHeight: 4,
                maxHeight: 28
            )

            RandomBar(
                isPlaying:
                    audioPlayer.isPlaying,
                minHeight: 6,
                maxHeight: 22
            )
        }

        .frame(
            width: 30,
            height: 30
        )
    }
}


// MARK: - Equalizer Bar

struct RandomBar: View {

    let isPlaying: Bool

    let minHeight: CGFloat

    let maxHeight: CGFloat


    @State private var height:
        CGFloat = 8


    var body: some View {

        Capsule()

            .frame(
                width: 4,
                height:
                    isPlaying
                    ? height
                    : 8
            )

            .task(
                id:
                    isPlaying
            ) {

                guard isPlaying else {

                    withAnimation(
                        .easeOut(
                            duration: 0.15
                        )
                    ) {

                        height = 8
                    }

                    return
                }


                while
                    !Task.isCancelled
                    &&
                    isPlaying
                {

                    let newHeight =
                        CGFloat.random(
                            in:
                                minHeight
                                ...
                                maxHeight
                        )


                    let duration =
                        Double.random(
                            in:
                                0.08
                                ...
                                0.30
                        )


                    let delay =
                        Double.random(
                            in:
                                0.02
                                ...
                                0.20
                        )


                    withAnimation(
                        .easeInOut(
                            duration:
                                duration
                        )
                    ) {

                        height =
                            newHeight
                    }


                    let totalNanoseconds =
                        UInt64(
                            (
                                duration
                                +
                                delay
                            )
                            *
                            1_000_000_000
                        )


                    try?
                        await Task.sleep(
                            nanoseconds:
                                totalNanoseconds
                        )
                }
            }
    }
}


// MARK: - Preview

#Preview {

    ContentView()

        .environment(
            MusicLibraryManager()
        )

        .environment(
            AudioPlayerManager()
        )
}
// Capture each card independently: the same song can appear in several Home sections.
struct PlayerCoverLaunchSource: ViewModifier {
    let song: Song
    let coverSize: CGFloat
    let action: () -> Void
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(MiniPlayerPresentation.self) private var presentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Geometry is only needed when tapping. Updating it must not redraw cards
    // (and decode their artwork) on every scrolling frame.
    @State private var geometry = CoverLaunchGeometry()
    @State private var launchImage: UIImage?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { geometry.frame = $0 }
            .task(id: SongArtworkKey(song, pixels: 500)) {
                launchImage = nil
                let image = await SongArtworkLoader.image(for: song, key: SongArtworkKey(song, pixels: 500))
                guard !Task.isCancelled else { return }
                launchImage = image
            }
            .onTapGesture {
                let frame = geometry.frame
                if audioPlayer.currentSong == nil && !reduceMotion && frame.width > 0 {
                    presentation.entranceFrame = CGRect(origin: frame.origin,
                        size: CGSize(width: coverSize, height: coverSize))
                    presentation.entranceImage = launchImage
                    presentation.entranceSong = song
                }
                action()
                if audioPlayer.currentSong?.id != song.id {
                    presentation.entranceSong = nil
                    presentation.entranceImage = nil
                }
            }
    }
}

private final class CoverLaunchGeometry {
    var frame: CGRect = .zero
}

private struct CoverToMiniPlayerEntrance: View {
    let song: Song
    let image: UIImage?
    let source: CGRect
    let destination: CGRect
    let container: CGRect
    let completion: () -> Void
    @State private var traveling = false

    var body: some View {
        let x = (traveling ? destination.minX : source.minX) - container.minX
        let y = (traveling ? destination.minY : source.minY) - container.minY
        ZStack(alignment: .topLeading) {
            // Fixed layout; only layer transforms animate. No player gestures, marquee,
            // UIKit route picker, image decoding or per-frame view-builder interpolation.
            Capsule().fill(.clear)
                .frame(width: destination.width, height: 52)
                .glassEffect(.regular, in: .capsule)
                .scaleEffect(x: traveling ? 1 : source.width / max(1, destination.width),
                             y: traveling ? 1 : source.height / 52, anchor: .topLeading)
                .offset(x: x, y: y)

            MiniPlayerEntranceRow(song: song, image: image)
                .frame(width: destination.width, height: 52)
                .opacity(traveling ? 1 : 0)
                .animation(.easeOut(duration: 0.14).delay(0.22), value: traveling)
                .offset(x: destination.minX - container.minX, y: destination.minY - container.minY)

            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Rectangle().fill(.thinMaterial).overlay { Image(systemName: "music.note").font(.largeTitle) } }
            }
            .opacity(traveling ? 0 : 1)
            .animation(.easeIn(duration: 0.18).delay(0.18), value: traveling)
            .frame(width: source.width, height: source.height)
            .clipShape(.rect(cornerRadius: 16))
            .scaleEffect(x: traveling ? 32 / max(1, source.width) : 1,
                         y: traveling ? 32 / max(1, source.height) : 1, anchor: .topLeading)
            .offset(x: x + (traveling ? 14 : 0), y: y + (traveling ? 10 : 0))
        }
        .task {
            // Give the cover-sized surface a rendered frame before it travels.
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.36), completionCriteria: .removed) {
                traveling = true
            } completion: {
                completion()
            }
        }
    }
}

private struct MiniPlayerEntranceRow: View {
    let song: Song
    let image: UIImage?
    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Group {
                    if let image { Image(uiImage: image).resizable().scaledToFill() }
                    else { Image(systemName: "music.note").frame(maxWidth: .infinity, maxHeight: .infinity).background(.thinMaterial) }
                }
                .frame(width: 32, height: 32).clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.system(size: 14, weight: .medium)).lineLimit(1).frame(height: 17)
                    Text(song.artist).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.trailing, 8)
            Image(systemName: "airplay.audio").frame(width: 30, height: 44)
            Image(systemName: "pause.fill").font(.system(size: 19, weight: .semibold)).frame(width: 44, height: 44)
        }
        .padding(.leading, 14).padding(.trailing, 4)
    }
}

// Shared by the stationary mini player and the full-window expansion layer.
@Observable
final class MiniPlayerPresentation {
    var entranceSong: Song?
    var entranceImage: UIImage?
    var entranceFrame: CGRect = .zero
    var dockSlotFrame: CGRect = .zero
    var dockFrame: CGRect = .zero
    var containerFrame: CGRect = .zero
    private(set) var homeCardSong: Song?
    private(set) var sourceFrame: CGRect = .zero
    private(set) var progress: CGFloat = 0
    private(set) var isVisible = false
    private(set) var isExpanded = false
    private(set) var isTrackingOpening = false
    /// True once Now Playing rests fully open: its own cover is shown again and
    /// the flying copy used during the transition is removed.
    private(set) var artworkSettled = false
    private var isTrackingClosing = false
    private var token = UUID()

    /// Whether Now Playing takes the touches. False as soon as a close starts,
    /// while the surface still shrinks: tabs, lists and the mini player under it
    /// answer at once instead of after the animation.
    var capturesTouches: Bool {
        isVisible && (isExpanded || isTrackingOpening || isTrackingClosing)
    }

    private var travel: CGFloat {
        max(1, sourceFrame.minY - containerFrame.minY)
    }

    private func prepare() -> Bool {
        guard dockFrame.width > 0, containerFrame.height > 0 else { return false }
        homeCardSong = nil
        sourceFrame = dockFrame
        token = UUID()
        artworkSettled = false
        isVisible = true
        return true
    }

    func updateOpening(translation: CGFloat) {
        guard !isExpanded else { return }
        if !isTrackingOpening {
            guard !isVisible, translation < 0, prepare() else { return }
            isTrackingOpening = true
        }
        // Source top minus finger translation: no lagging animation while held.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            progress = min(1, max(0, -translation / travel))
        }
    }

    func finishOpening(velocity: CGFloat, reduceMotion: Bool) {
        guard isTrackingOpening else { return }
        isTrackingOpening = false
        let open = velocity < -650 || (velocity <= 650 && progress > 0.35)
        settle(open: open, reduceMotion: reduceMotion)
    }

    func cancelOpening(reduceMotion: Bool) {
        guard isTrackingOpening else { return }
        isTrackingOpening = false
        settle(open: false, reduceMotion: reduceMotion)
    }

    func open(reduceMotion: Bool) {
        // Tapped again while it still closes: turn around from where it is.
        if isVisible && !isExpanded && !isTrackingOpening && !isTrackingClosing {
            settle(open: true, reduceMotion: reduceMotion)
            return
        }
        guard !isVisible, prepare() else { return }
        let openingToken = token
        Task { @MainActor in
            // Mount the collapsed surface before animating a tap-open.
            await Task.yield()
            guard token == openingToken, isVisible else { return }
            settle(open: true, reduceMotion: reduceMotion)
        }
    }

    func openFromHomeCard(song: Song, frame: CGRect, reduceMotion: Bool) {
        guard !isVisible else { return }
        guard frame.width > 0, frame.height > 0, containerFrame.height > 0 else {
            open(reduceMotion: reduceMotion)
            return
        }
        sourceFrame = frame
        homeCardSong = song
        token = UUID()
        artworkSettled = false
        isVisible = true
        let openingToken = token
        Task { @MainActor in
            await Task.yield()
            guard token == openingToken, isVisible else { return }
            settle(open: true, reduceMotion: reduceMotion)
        }
    }

    func close(reduceMotion: Bool) {
        guard isVisible else { return }
        settle(open: false, reduceMotion: reduceMotion)
    }

    func updateClosing(translation: CGFloat) {
        guard isExpanded else { return }
        if !isTrackingClosing {
            isTrackingClosing = true
            token = UUID()
            artworkSettled = false
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            progress = min(1, max(0, 1 - translation / travel))
        }
    }

    func finishClosing(velocity: CGFloat, reduceMotion: Bool) {
        guard isTrackingClosing else { return }
        isTrackingClosing = false
        let close = velocity > 650 || (velocity >= -650 && progress < 0.65)
        settle(open: !close, reduceMotion: reduceMotion)
    }

    func cancelClosing(reduceMotion: Bool) {
        guard isTrackingClosing else { return }
        isTrackingClosing = false
        settle(open: true, reduceMotion: reduceMotion)
    }

    private func settle(open: Bool, reduceMotion: Bool) {
        let currentToken = UUID()
        token = currentToken
        // This is the interaction destination, not an animation-completion flag.
        // Buttons and closing gestures must work while a tap-open is still moving.
        isExpanded = open
        artworkSettled = false
        let animation: Animation = reduceMotion
            ? .linear(duration: 0.12)
            : open ? .spring(response: 0.4, dampingFraction: 0.88)
                   : .spring(response: 0.34, dampingFraction: 0.92)
        // Logically complete: the hand-off happens when the motion is visually
        // done, not after the spring's last imperceptible settling.
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            progress = open ? 1 : 0
        } completion: {
            guard self.token == currentToken else { return }
            self.isVisible = open
            self.artworkSettled = open
            if self.homeCardSong != nil {
                // At full size the source rectangle no longer affects the surface.
                // Every close keeps the original Now Playing -> MiniPlayer transition.
                if open {
                    let slot = self.dockSlotFrame
                    if slot.width > 0 {
                        // A card can start playback before the first dock has reported its frame.
                        self.sourceFrame = CGRect(x: slot.minX + 16, y: slot.minY + 12,
                                                  width: max(52, slot.width - 32), height: 52)
                    } else if self.dockFrame.width > 0 {
                        self.sourceFrame = self.dockFrame
                    }
                }
                self.homeCardSong = nil
            }
        }
    }

    func cancelInteraction() {
        guard isTrackingOpening || isTrackingClosing else { return }
        token = UUID()
        isTrackingOpening = false
        isTrackingClosing = false
        progress = isExpanded ? 1 : 0
        isVisible = isExpanded
        artworkSettled = isExpanded
    }

    func reset() {
        homeCardSong = nil
        token = UUID()
        progress = 0
        isVisible = false
        isExpanded = false
        artworkSettled = false
        isTrackingOpening = false
        isTrackingClosing = false
    }
}

private struct ExpandedPlayerSurface: View {
    let presentation: MiniPlayerPresentation
    let bounds: CGRect
    let safeInsets: EdgeInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AudioPlayerManager.self) private var audioPlayer
    @State private var renderedArtwork = PlayerArtworkImages.empty
    @State private var artworkFrame: CGRect = .zero
    @AppStorage(ThemeSettingsView.fullCoverKey) private var fullCover = false
    // Extend only the surface, keeping controls at their original safe-area positions.
    private let edgeBleed: CGFloat = 2

    /// The cover flies between the compact player and Now Playing instead of fading.
    private var flyingArtwork: Bool {
        // A full-screen cover stays in place and shrinks with the player instead of flying.
        renderedArtwork.cover != nil && artworkFrame.width > 0 && !presentation.artworkSettled
            && !(fullCover && artworkFrame.width >= 120)
    }

    /// Where the compact cover sits inside the surface when it is collapsed.
    private var compactArtwork: (frame: CGRect, radius: CGFloat) {
        if presentation.homeCardSong != nil {
            // Mirrors HomeNowPlayingCardFace's layout.
            return (HomeNowPlayingCardFace.coverFrame(for: presentation.sourceFrame.size), 12)
        }
        return (CGRect(x: 14, y: 10, width: 32, height: 32), 6)
    }

    private var rectangle: CGRect {
        let source = presentation.sourceFrame.offsetBy(
            dx: -bounds.minX, dy: -bounds.minY
        )
        let p = presentation.progress
        return CGRect(
            x: source.minX * (1 - p),
            y: source.minY * (1 - p) - edgeBleed * p,
            width: source.width + (bounds.width - source.width) * p,
            height: source.height + (bounds.height + 2 * edgeBleed - source.height) * p
        )
    }

    var body: some View {
        let rect = rectangle
        let p = presentation.progress
        let compactOpacity = min(1, max(0, (1 - p) / 0.30))
        let backgroundProgress = min(1, max(0, p / 0.15))
        let shape = RoundedRectangle(
            cornerRadius: (presentation.homeCardSong == nil ? 26 : 22) * (1 - p), style: .continuous
        )

        ZStack(alignment: .topLeading) {
            // Same backdrop, same full-screen dimensions at EVERY progress value.
            // Its top pixels are revealed first; no temporary black surface.
            NowPlayingBackdrop(image: renderedArtwork.background, animated: presentation.isVisible)
                .frame(width: bounds.width, height: bounds.height + 2 * edgeBleed)
                .opacity(backgroundProgress)
                .allowsHitTesting(false)

            NowPlayingView(
                onClose: { presentation.close(reduceMotion: reduceMotion) },
                onCloseDrag: { presentation.updateClosing(translation: $0) },
                onCloseDragEnd: {
                    presentation.finishClosing(
                        velocity: $0, reduceMotion: reduceMotion
                    )
                },
                onCloseDragCancel: {
                    presentation.cancelClosing(reduceMotion: reduceMotion)
                },
                renderedArtwork: renderedArtwork,
                drawsBackground: false,
                tracksSliderGeometry: presentation.isExpanded,
                artworkHidden: flyingArtwork,
                onArtworkFrame: { frame in
                    if frame.width > 0 && artworkFrame != frame { artworkFrame = frame }
                },
                topInset: safeInsets.top
            )
            .padding(.top, safeInsets.top)
            .padding(.bottom, safeInsets.bottom)
            .frame(width: bounds.width, height: bounds.height)
            .coordinateSpace(.named(NowPlayingView.coordinateSpaceName))
            // Controls rise into place while the surface grows.
            .offset(y: edgeBleed * p + 36 * (1 - p))
            .scaleEffect(0.96 + 0.04 * p, anchor: .top)
            .opacity(min(1, max(0, (p - 0.08) / 0.27)))
            .accessibilityHidden(!presentation.isVisible)
            .allowsHitTesting(presentation.isExpanded)

            // Includes artwork, title, artist, AirPlay and playback controls.
            // Appears progressively during closing, not only at the endpoint.
            if let song = presentation.homeCardSong {
                HomeNowPlayingCardFace(song: song, size: presentation.sourceFrame.size, showsPlaybackSymbol: true)
                    .opacity(compactOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                MiniPlayerTransitionRow(backgroundProgress: backgroundProgress)
                    .frame(width: max(52, presentation.sourceFrame.width), height: 52)
                    .opacity(compactOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            // Stays mounted so a close starts from where the real cover rests;
            // only its visibility flips, without animation, at the hand-off.
            if artworkFrame.width > 0, let cover = renderedArtwork.cover {
                let start = compactArtwork
                // The small header cover of the lyrics and queue view does not breathe.
                let compactLanding = artworkFrame.width < 120
                let fullLanding = fullCover && !compactLanding
                let scale = compactLanding || fullLanding ? 1 : NowPlayingView.artworkScale(
                    isPlaying: audioPlayer.isPlaying, isPreparing: audioPlayer.isPreparingAudio)
                let landing = artworkFrame.offsetBy(dx: 0, dy: edgeBleed)
                let target = landing.insetBy(dx: landing.width * (1 - scale) / 2,
                                             dy: landing.height * (1 - scale) / 2)
                let frame = CGRect(
                    x: start.frame.minX + (target.minX - start.frame.minX) * p,
                    y: start.frame.minY + (target.minY - start.frame.minY) * p,
                    width: start.frame.width + (target.width - start.frame.width) * p,
                    height: start.frame.height + (target.height - start.frame.height) * p
                )
                let landingRadius = compactLanding ? 10 : fullLanding ? 0 : NowPlayingView.artworkCornerRadius * scale
                let radius = start.radius + (landingRadius - start.radius) * p
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: max(1, frame.width), height: max(1, frame.height))
                    // Landing full screen, the bottom fades like the real cover.
                    .mask {
                        ZStack {
                            Rectangle().opacity(fullLanding ? 1 - Double(min(1, max(0, p))) : 1)
                            LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.55),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                            .opacity(fullLanding ? Double(min(1, max(0, p))) : 0)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: max(0, radius), style: .continuous))
                    .shadow(color: .black.opacity(0.4 * Double(min(1, max(0, p)))),
                            radius: 30 * max(0, p), y: 18 * max(0, p))
                    .offset(x: frame.minX, y: frame.minY)
                    .opacity(flyingArtwork ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(
            width: max(1, rect.width), height: max(1, rect.height),
            alignment: .topLeading
        )
        .contentShape(shape)
        .clipShape(shape)
        // Preserve the continuous Liquid Glass surface throughout expansion and closing.
        // Glass only while it moves: fully open, the player is opaque anyway and the
        // glass would be recomputed over the whole screen for nothing.
        .glassEffect(presentation.isExpanded && presentation.artworkSettled ? Glass.identity : Glass.regular.interactive(),
                     in: shape)
        .offset(x: rect.minX, y: rect.minY)
        .accessibilityAction(.escape) {
            presentation.close(reduceMotion: reduceMotion)
        }
        .task(id: "\(audioPlayer.currentSong?.id.uuidString ?? "")-\(audioPlayer.currentSong?.artworkRevision ?? 0)") {
            let images = await PlayerArtworkImages.cached(song: audioPlayer.currentSong)
            guard !Task.isCancelled else { return }
            renderedArtwork = images
        }
    }
}
