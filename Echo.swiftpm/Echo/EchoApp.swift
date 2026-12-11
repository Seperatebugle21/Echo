import SwiftUI
import AppIntents


@main
struct EchoApp: App {

    // Must stay the first stored property: properties initialize in order, and a
    // staged backup has to be in place before the library managers below load.
    private let restoredBackup: Void = {
        if EchoBackup.applyPendingRestore() != nil {
            UserDefaults.standard.set(true, forKey: "backup.justRestored")
        }
    }()

    // Before anything reads "selectedLanguage": follow the iOS language until the user picks one.
    private let registeredLanguage: Void = EchoLanguage.registerDefault()
    private let sourceLyrics: Void = SourceRepositoryStore.installLyricsLookup()

    @UIApplicationDelegateAdaptor(
        EchoAppDelegate.self
    )
    private var appDelegate


    @AppStorage(
        "selectedLanguage"
    )
    private var selectedLanguage:
        String = "en"


    @AppStorage(
        "appearanceMode"
    )
    private var appearanceMode =
        "system"


    @AppStorage(
        "hasCompletedEchoOnboarding"
    )
    private var hasCompletedEchoOnboarding =
        false


    @Environment(
        \.scenePhase
    )
    private var scenePhase


    @State private var library =
        MusicLibraryManager.shared


    @State private var audioPlayer =
        AudioPlayerManager.shared

    // Restore the Home selection before the first Home body is rendered.
    @State private var catalog = OnlineMusicCatalogStore.shared

    @State private var showsLaunchSplash = true


    var body: some Scene {

        WindowGroup {

            Group {

                if hasCompletedEchoOnboarding {

                    ContentView()
                        .transition(
                            .opacity
                        )

                } else {

                    EchoOnboardingView {

                        withAnimation(
                            .easeInOut(
                                duration: 0.55
                            )
                        ) {

                            hasCompletedEchoOnboarding =
                                true
                        }
                    }
                    .transition(
                        .opacity
                    )
                }
            }

            .animation(
                .easeInOut(
                    duration: 0.55
                ),
                value:
                    hasCompletedEchoOnboarding
            )
            .overlay {
                if showsLaunchSplash {
                    EchoLaunchOverlay {
                        showsLaunchSplash = false
                    }
                }
            }


            // MARK: - Mornye

            .mornyePresentation()


            // MARK: - Language

            .environment(
                \.locale,
                Locale(
                    identifier:
                        selectedLanguage
                )
            )

            .id(
                selectedLanguage
            )

            .onChange(of: selectedLanguage) {
                EchoWidgetSnapshotPublisher.requestUpdate()
            }


            // MARK: - Shared Managers

            .environment(
                library
            )

            .environment(
                audioPlayer
            )


            // MARK: - Appearance

            .echoThemeRoot()


            // MARK: - Prepare Background Fetch

            .task {
                EchoShortcuts.updateAppShortcutParameters()
                PodcastStore.shared.prepare()
                // Echo Online reports what plays to friends from launch on, when signed in.
                _ = EchoOnline.shared
                EchoWidgetSnapshotPublisher.refresh()

                FetchDownloadEngine.shared
                    .prepare()


                await FetchManager.shared
                    .restoreBackgroundDownloads()
            }
            .task { await library.enrichMissingTags() }
            .task(id: hasCompletedEchoOnboarding) {
                guard hasCompletedEchoOnboarding else { return }
                while library.isLoadingArtists {
                    do { try await Task.sleep(for: .milliseconds(20)) }
                    catch { return }
                }
                guard !Task.isCancelled else { return }
                catalog.prepareHomeIfNeeded(localArtistNames: library.artistGroups.map(\.name))
            }
            .task { await PodcastNotifications.shared.refresh() }
            .task { EchoLink.shared.startDeviceChannel() }


            // MARK: - Spotify Callback

            .onOpenURL { url in

                if EchoWidgetDeepLink.handle(url) {
                    return
                }

                // Echo Online: a confirmation or sign-in link that returns to echo://auth-callback.
                if url.scheme?.lowercased() == "echo", url.host?.lowercased() == "auth-callback" {
                    try? EchoOnline.shared.finishSignIn(callback: url)
                    return
                }

                // Mornye's links, its widget and audio files opened with Echo.
                if MornyePresenter.shared.handle(url) {
                    return
                }

                Task {

                    await SpotifyManager.shared
                        .handleCallback(
                            url:
                                url
                        )
                }
            }


            // MARK: - Fetch Completed

            .onReceive(
                NotificationCenter
                    .default
                    .publisher(
                        for:
                            .echoFetchCompleted
                    )
            ) { _ in

                library
                    .syncDocumentsFolder()
                Task {
                    await library.enrichMissingTags()
                    await PodcastNotifications.shared.refresh()
                }
            }
        }


        // MARK: - Scene Phase

        .onChange(
            of:
                scenePhase
        ) { _, newPhase in
            audioPlayer.savePodcastPosition()
            PodcastStore.shared.flush()
            // Waiting play dates are written as soon as Echo leaves the foreground,
            // so swiping the app away never loses them.
            if newPhase != .active { library.applyPendingPlayDates() }
            if newPhase == .background {
                library.flushSongChanges(); EqualizerSettings.shared.flush(); RecommendationManager.shared.flush()
                PodcastNotifications.shared.schedule()
            }
            EchoWidgetSnapshotPublisher.refresh()

            if newPhase ==
                .active
            {

                library
                    .syncDocumentsFolder()


                FetchDownloadEngine.shared
                    .resumeLiveCompletedTransfers()


                // Echo Link: listen to the PC again at once.
                EchoLink.shared
                    .deviceChannelBecameActive()


                Task {

                    await FetchManager.shared
                        .restoreBackgroundDownloads()
                }
            }
        }
    }


    // MARK: - Appearance

    private var colorScheme:
        ColorScheme?
    {

        switch appearanceMode {

        case "dark":

            return .dark


        case "light":

            return .light


        default:

            return nil
        }
    }
}
