import SwiftUI

@main
struct EchoWatchApp: App {
    init() {
        WatchLibrary.shared.load()
        WatchConnection.shared.start()
        _ = WatchPlayer.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

/// Two pages, like Spotify and Music on the Watch: what plays, then the library.
/// The device at the top left chooses between the iPhone and the Watch itself.
struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingDevice = false

    var body: some View {
        @Bindable var model = WatchModel.shared
        NavigationStack(path: $model.path) {
            TabView(selection: $model.page) {
                NowPlayingPage()
                    .tag(WatchPage.nowPlaying)
                LibraryPage()
                    .tag(WatchPage.library)
            }
            .tabViewStyle(.verticalPage)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        choosingDevice = true
                    } label: {
                        Image(systemName: model.device == .phone ? "iphone" : "applewatch")
                            .foregroundStyle(model.accent)
                    }
                    .accessibilityLabel(Text("watch_device_title"))
                }
            }
            .navigationDestination(for: WatchRoute.self) { route in
                switch route {
                case .songs:
                    SongListView(title: String(localized: "songs_title"), songs: WatchLibrary.shared.songs, playlist: nil)
                case .playlist(let id):
                    if let playlist = WatchLibrary.shared.playlists.first(where: { $0.id == id }) {
                        SongListView(title: playlist.name, songs: WatchLibrary.shared.songs(in: playlist), playlist: playlist)
                    }
                case .downloads:
                    DownloadsView()
                }
            }
        }
        .tint(model.accent)
        .sheet(isPresented: $choosingDevice) {
            DevicePicker()
        }
        .onAppear { model.autoChoose() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.autoChoose()
            WatchConnection.shared.send(.requestState)
        }
    }
}
