import UIKit
import Intents


// ============================================================
// MARK: - App Delegate
// ============================================================

final class EchoAppDelegate:
    NSObject,
    UIApplicationDelegate {


    // ========================================================
    // MARK: - Launch
    // ========================================================

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions:
            [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {

        PodcastNotifications.shared.registerBackgroundTask()
        FetchBackgroundState.startObserving()
        EchoDiagnostics.shared.start()
        configureSiriMediaContext()
        PythonSelfTest.runIfRequested()
        // Echo on Apple Watch: remote for this iPhone, library and downloads.
        WatchLinkPhone.shared.start()

        return true
    }


    // ========================================================
    // MARK: - Siri Media Context
    // ========================================================

    private func configureSiriMediaContext() {

        Task {
            @MainActor in


            let context =
                INMediaUserContext()


            context.numberOfLibraryItems =
                MusicLibraryManager.shared
                    .songs
                    .count


            // Echo itself doesn't require a paid
            // music subscription.

            context.subscriptionStatus =
                .notSubscribed


            context.becomeCurrent()


            print(
                "Echo Siri media context actief:",
                MusicLibraryManager.shared
                    .songs
                    .count,
                "songs"
            )
        }
    }


    // ========================================================
    // MARK: - Background Downloads
    // ========================================================

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler:
            @escaping
            () -> Void
    ) {

        if identifier == PodcastStore.sessionIdentifier {
            PodcastStore.shared.handleBackgroundEvents(completion: completionHandler)
            return
        }
        FetchDownloadEngine.shared
            .handleBackgroundEvents(
                identifier:
                    identifier,

                completionHandler:
                    completionHandler
            )
    }


    // ========================================================
    // MARK: - Siri Handler
    // ========================================================

    func application(
        _ application: UIApplication,
        handlerFor intent: INIntent
    ) -> Any? {

        if intent is
            INPlayMediaIntent {

            print(
                "Siri -> Echo INPlayMediaIntent"
            )


            return EchoMediaIntentHandler()
        }


        return nil
    }
}


// ============================================================
// MARK: - Media Handler
// ============================================================

final class EchoMediaIntentHandler:
    NSObject,
    INPlayMediaIntentHandling {


    // ========================================================
    // MARK: - Resolve Media
    // ========================================================

    func resolveMediaItems(
        for intent: INPlayMediaIntent,
        with completion:
            @escaping (
                [INPlayMediaMediaItemResolutionResult]
            ) -> Void
    ) {

        Task {
            @MainActor in


            let library =
                MusicLibraryManager.shared


            // ------------------------------------------------
            // Already has Echo identifier
            // ------------------------------------------------

            if
                let existing =
                    intent.mediaItems?
                        .first,

                let identifier =
                    existing.identifier,

                let uuid =
                    UUID(
                        uuidString:
                            identifier
                    ) {

                if let song =
                    library.songs
                        .first(
                            where: {

                                $0.id ==
                                    uuid
                            }
                        ) {

                    completion(
                        [
                            .success(
                                with:
                                    makeSongItem(
                                        song
                                    )
                            )
                        ]
                    )


                    return
                }


                if let playlist =
                    library.playlists
                        .first(
                            where: {

                                $0.id ==
                                    uuid
                            }
                        ) {

                    completion(
                        [
                            .success(
                                with:
                                    makePlaylistItem(
                                        playlist
                                    )
                            )
                        ]
                    )


                    return
                }
            }


            if let identifier = intent.mediaItems?.first?.identifier,
               let item = EchoSiriMediaPicks.item(for: identifier) {
                completion([.success(with: item)])
                return
            }

            // "Play music in Echo", "Play something", "Shuffle my music": no
            // title at all. Echo picks to your taste instead of saying it
            // doesn't support that.
            guard let search =
                intent.mediaSearch,
                  EchoSiriMediaPicks.hasTerms(search)
            else {

                completion(
                    [
                        .success(
                            with:
                                EchoSiriMediaPicks.forYouItem()
                        )
                    ]
                )


                return
            }

            // "Play music by <artist>" / "Play some <genre>".
            if search.mediaType == .artist || search.mediaType == .genre,
               let item = EchoSiriMediaPicks.resolveGroup(search) {
                completion([.success(with: item)])
                return
            }


            let name =
                search.mediaName ??
                ""


            let artist =
                search.artistName ??
                ""


            let album =
                search.albumName ??
                ""


            print(
                "Siri zoekt:",
                name,
                "| artist:",
                artist,
                "| album:",
                album,
                "| type:",
                search.mediaType.rawValue
            )


            // =================================================
            // Playlist
            // =================================================

            if search.mediaType ==
                .playlist {

                resolvePlaylist(
                    query:
                        name,

                    library:
                        library,

                    completion:
                        completion
                )


                return
            }


            // =================================================
            // Songs
            // =================================================

            let songResults =
                scoredSongs(
                    library:
                        library,

                    name:
                        name,

                    artist:
                        artist,

                    album:
                        album
                )


            if let top =
                songResults.first {

                // Strong match

                if
                    songResults.count ==
                        1
                    ||
                    top.score >=
                        850
                    ||
                    (
                        songResults.count >
                            1
                        &&
                        top.score -
                        songResults[1].score
                        >=
                        120
                    ) {

                    completion(
                        [
                            .success(
                                with:
                                    makeSongItem(
                                        top.song
                                    )
                            )
                        ]
                    )


                    return
                }


                let alternatives =
                    Array(
                        songResults
                            .prefix(
                                5
                            )
                            .map {

                                makeSongItem(
                                    $0.song
                                )
                            }
                    )


                completion(
                    [
                        .disambiguation(
                            with:
                                alternatives
                        )
                    ]
                )


                return
            }


            // ------------------------------------------------
            // Maybe Siri failed to classify a playlist.
            // Try playlist names as fallback.
            // ------------------------------------------------

            let playlists =
                scoredPlaylists(
                    library:
                        library,

                    query:
                        name
                )


            if let playlist =
                playlists.first,
               playlist.score >=
                650 {

                completion(
                    [
                        .success(
                            with:
                                makePlaylistItem(
                                    playlist.playlist
                                )
                        )
                    ]
                )


                return
            }


            // Not a title or playlist: maybe an artist or genre.
            if let item = EchoSiriMediaPicks.resolveGroup(search) {
                completion([.success(with: item)])
                return
            }

            // Only "music"/"songs" itself (Siri sometimes passes that as the name).
            if EchoSiriMediaPicks.isGenericMusic(name) {
                completion([.success(with: EchoSiriMediaPicks.forYouItem())])
                return
            }


            completion(
                [
                    .unsupported()
                ]
            )
        }
    }


    // ========================================================
    // MARK: - Playlist Resolve
    // ========================================================

    @MainActor
    private func resolvePlaylist(
        query: String,
        library: MusicLibraryManager,
        completion:
            @escaping (
                [INPlayMediaMediaItemResolutionResult]
            ) -> Void
    ) {

        let results =
            scoredPlaylists(
                library:
                    library,

                query:
                    query
            )


        guard let first =
            results.first
        else {

            completion(
                [
                    .unsupported()
                ]
            )


            return
        }


        if
            results.count ==
                1
            ||
            first.score >=
                850
            ||
            (
                results.count >
                    1
                &&
                first.score -
                results[1].score
                >=
                120
            ) {

            completion(
                [
                    .success(
                        with:
                            makePlaylistItem(
                                first.playlist
                            )
                    )
                ]
            )


            return
        }


        completion(
            [
                .disambiguation(
                    with:
                        Array(
                            results
                                .prefix(
                                    5
                                )
                                .map {

                                    makePlaylistItem(
                                        $0.playlist
                                    )
                                }
                        )
                )
            ]
        )
    }


    // ========================================================
    // MARK: - Confirm
    // ========================================================

    func confirm(
        intent: INPlayMediaIntent,
        completion:
            @escaping (
                INPlayMediaIntentResponse
            ) -> Void
    ) {

        completion(
            INPlayMediaIntentResponse(
                code:
                    .ready,

                userActivity:
                    nil
            )
        )
    }


    // ========================================================
    // MARK: - Handle
    // ========================================================

    func handle(
        intent: INPlayMediaIntent,
        completion:
            @escaping (
                INPlayMediaIntentResponse
            ) -> Void
    ) {

        Task {
            @MainActor in


            let library =
                MusicLibraryManager.shared


            let audio =
                AudioPlayerManager.shared


            // =================================================
            // Taste mix, artist or genre
            // =================================================

            let identifier = intent.mediaItems?.first?.identifier
            if identifier.flatMap(EchoSiriMediaPicks.item(for:)) != nil ||
                intent.mediaSearch.map(EchoSiriMediaPicks.hasTerms) != true && intent.mediaItems?.isEmpty != false {
                if EchoSiriMediaPicks.play(identifier: identifier ?? EchoSiriMediaPicks.forYouID,
                                           shuffled: intent.playShuffled == true) {
                    applyOptions(intent: intent, audio: audio)
                    success(completion)
                } else {
                    completion(INPlayMediaIntentResponse(code: .failure, userActivity: nil))
                }
                return
            }

            // =================================================
            // Resolved identifier
            // =================================================

            if
                let item =
                    intent.mediaItems?
                        .first,

                let identifier =
                    item.identifier,

                let uuid =
                    UUID(
                        uuidString:
                            identifier
                    ) {


                if let playlist =
                    library.playlists
                        .first(
                            where: {

                                $0.id ==
                                    uuid
                            }
                        ) {

                    if play(
                        playlist:
                            playlist,

                        library:
                            library,

                        audio:
                            audio,

                        intent:
                            intent
                    ) {

                        success(
                            completion
                        )


                        return
                    }
                }


                if let song =
                    library.songs
                        .first(
                            where: {

                                $0.id ==
                                    uuid
                            }
                        ) {

                    if play(
                        song:
                            song,

                        library:
                            library,

                        audio:
                            audio,

                        intent:
                            intent
                    ) {

                        success(
                            completion
                        )


                        return
                    }
                }
            }


            // =================================================
            // Fallback search
            // =================================================

            if let search =
                intent.mediaSearch {

                let name =
                    search.mediaName ??
                    ""


                if search.mediaType ==
                    .playlist {

                    if let result =
                        scoredPlaylists(
                            library:
                                library,

                            query:
                                name
                        )
                        .first {

                        if play(
                            playlist:
                                result.playlist,

                            library:
                                library,

                            audio:
                                audio,

                            intent:
                                intent
                        ) {

                            success(
                                completion
                            )


                            return
                        }
                    }
                }


                if let result =
                    scoredSongs(
                        library:
                            library,

                        name:
                            name,

                        artist:
                            search.artistName ??
                            "",

                        album:
                            search.albumName ??
                            ""
                    )
                    .first {

                    if play(
                        song:
                            result.song,

                        library:
                            library,

                        audio:
                            audio,

                        intent:
                            intent
                    ) {

                        success(
                            completion
                        )


                        return
                    }
                }


                // Siri may have classified playlist incorrectly.

                if let result =
                    scoredPlaylists(
                        library:
                            library,

                        query:
                            name
                    )
                    .first,
                   result.score >=
                    650 {

                    if play(
                        playlist:
                            result.playlist,

                        library:
                            library,

                        audio:
                            audio,

                        intent:
                            intent
                    ) {

                        success(
                            completion
                        )


                        return
                    }
                }
            }


            completion(
                INPlayMediaIntentResponse(
                    code:
                        .failure,

                    userActivity:
                        nil
                )
            )
        }
    }


    // ========================================================
    // MARK: - Song Search
    // ========================================================

    @MainActor
    private func scoredSongs(
        library: MusicLibraryManager,
        name: String,
        artist: String,
        album: String
    ) -> [
        (
            song: Song,
            score: Int
        )
    ] {

        let fullQuery =
            [
                name,
                artist
            ]
            .filter {
                !$0.isEmpty
            }
            .joined(
                separator: " "
            )


        return library.songs
            .map {
                song in


                var value =
                    EchoSiriMatcher
                        .songScore(
                            song:
                                song,

                            query:
                                fullQuery.isEmpty
                                ? name
                                : fullQuery
                        )


                if !name.isEmpty {

                    value =
                        max(
                            value,

                            EchoSiriMatcher
                                .score(
                                    candidate:
                                        song.title,

                                    query:
                                        name
                                )
                        )
                }


                if !artist.isEmpty {

                    let artistValue =
                        EchoSiriMatcher
                            .score(
                                candidate:
                                    song.artist,

                                query:
                                    artist
                            )


                    if artistValue >=
                        600 {

                        value +=
                            250
                    }
                }


                if
                    !album.isEmpty,
                    let songAlbum =
                        song.album {

                    let albumValue =
                        EchoSiriMatcher
                            .score(
                                candidate:
                                    songAlbum,

                                query:
                                    album
                            )


                    if albumValue >=
                        600 {

                        value +=
                            150
                    }
                }


                return (
                    song:
                        song,

                    score:
                        value
                )
            }
            .filter {

                $0.score >=
                    500
            }
            .sorted {

                $0.score >
                    $1.score
            }
    }


    // ========================================================
    // MARK: - Playlist Search
    // ========================================================

    @MainActor
    private func scoredPlaylists(
        library: MusicLibraryManager,
        query: String
    ) -> [
        (
            playlist: Playlist,
            score: Int
        )
    ] {

        library.playlists
            .map {
                playlist in


                (
                    playlist:
                        playlist,

                    score:
                        EchoSiriMatcher
                            .score(
                                candidate:
                                    playlist.displayName(),

                                query:
                                    query
                            )
                )
            }
            .filter {

                $0.score >=
                    500
            }
            .sorted {

                $0.score >
                    $1.score
            }
    }


    // ========================================================
    // MARK: - Play Song
    // ========================================================

    @MainActor
    private func play(
        song: Song,
        library: MusicLibraryManager,
        audio: AudioPlayerManager,
        intent: INPlayMediaIntent
    ) -> Bool {

        guard
            let url =
                library.getURL(
                    for:
                        song
                ),

            FileManager.default
                .fileExists(
                    atPath:
                        url.path
                )
        else {

            return false
        }


        audio.allSongs =
            library.songs


        audio.play(
            song:
                song,

            url:
                url,

            queue:
                library.songs
        )


        applyOptions(
            intent:
                intent,

            audio:
                audio
        )


        return true
    }


    // ========================================================
    // MARK: - Play Playlist
    // ========================================================

    @MainActor
    private func play(
        playlist: Playlist,
        library: MusicLibraryManager,
        audio: AudioPlayerManager,
        intent: INPlayMediaIntent
    ) -> Bool {

        var songs = library.songs(in: playlist)


        guard !songs.isEmpty
        else {

            return false
        }


        // If Siri asks for shuffled playback,
        // shuffle before selecting the first song.

        if intent.playShuffled ==
            true {

            songs.shuffle()
        }


        guard
            let first =
                songs.first,

            let url =
                library.getURL(
                    for:
                        first
                )
        else {

            return false
        }


        audio.allSongs =
            library.songs


        audio.play(
            song:
                first,

            url:
                url,

            queue:
                songs
        )


        applyOptions(
            intent:
                intent,

            audio:
                audio
        )


        return true
    }


    // ========================================================
    // MARK: - Options
    // ========================================================

    @MainActor
    private func applyOptions(
        intent: INPlayMediaIntent,
        audio: AudioPlayerManager
    ) {

        if let shuffled =
            intent.playShuffled {

            audio.setShuffle(
                shuffled
            )
        }


        switch intent.playbackRepeatMode {

        case .all:

            audio.setRepeatMode(
                .all
            )


        case .one:

            audio.setRepeatMode(
                .one
            )


        case .none:

            audio.setRepeatMode(
                .off
            )


        default:

            break
        }
    }


    // ========================================================
    // MARK: - INMediaItem
    // ========================================================

    private func makeSongItem(
        _ song: Song
    ) -> INMediaItem {

        let artwork =
            song.coverData.map {

                INImage(
                    imageData:
                        $0
                )
            }


        return INMediaItem(
            identifier:
                song.id.uuidString,

            title:
                song.title,

            type:
                .song,

            artwork:
                artwork,

            artist:
                song.artist
        )
    }


    private func makePlaylistItem(
        _ playlist: Playlist
    ) -> INMediaItem {

        let artwork = playlist.builtinCoverID.flatMap(PlaylistCovers.url).flatMap { INImage(url: $0) } ??
            playlist.imageData.map {

                INImage(
                    imageData:
                        $0
                )
            }


        return INMediaItem(
            identifier:
                playlist.id.uuidString,

            title:
                playlist.displayName(),

            type:
                .playlist,

            artwork:
                artwork
        )
    }


    // ========================================================
    // MARK: - Success
    // ========================================================

    private func success(
        _ completion:
            @escaping (
                INPlayMediaIntentResponse
            ) -> Void
    ) {

        completion(
            INPlayMediaIntentResponse(
                code:
                    .success,

                userActivity:
                    nil
            )
        )
    }
}


// ============================================================
// MARK: - Siri media picks (taste mix, artist, genre)
// ============================================================

/// Requests Siri sends without a title ("play music in Echo") or with an artist
/// or genre instead of a song, which Echo used to reject as unsupported.
@MainActor
enum EchoSiriMediaPicks {
    static let forYouID = "echo.forYou"
    private static let artistPrefix = "echo.artist:"
    private static let genrePrefix = "echo.genre:"

    static func hasTerms(_ search: INMediaSearch) -> Bool {
        let terms = [search.mediaName, search.artistName, search.albumName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            + (search.genreNames ?? []) + (search.moodNames ?? [])
        return terms.contains { !$0.isEmpty && !isGenericMusic($0) }
    }

    /// "music", "muziek", "something", ... carry no title.
    static func isGenericMusic(_ value: String) -> Bool {
        let generic: Set<String> = [
            "music", "some music", "my music", "songs", "something", "anything", "a song",
            "muziek", "wat muziek", "mijn muziek", "iets", "nummers", "liedjes",
            "musique", "de la musique", "ma musique", "quelque chose",
            "musik", "etwas", "etwas musik", "meine musik",
            "musica", "mi musica", "algo", "qualcosa", "la mia musica",
            "a minha musica", "alguma coisa", "muzyka", "muzyke", "cos",
            "muzik", "bir seyler", "音楽", "何か", "음악", "아무거나", "音乐", "歌",
        ]
        let key = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return key.isEmpty || generic.contains(key)
    }

    static func forYouItem() -> INMediaItem {
        INMediaItem(identifier: forYouID, title: EchoSiriText.string("siri_for_you_title"), type: .music, artwork: nil)
    }

    static func item(for identifier: String) -> INMediaItem? {
        if identifier == forYouID { return forYouItem() }
        if identifier.hasPrefix(artistPrefix) {
            let name = String(identifier.dropFirst(artistPrefix.count))
            return INMediaItem(identifier: identifier, title: name, type: .artist, artwork: nil, artist: name)
        }
        if identifier.hasPrefix(genrePrefix) {
            return INMediaItem(identifier: identifier, title: String(identifier.dropFirst(genrePrefix.count)), type: .genre, artwork: nil)
        }
        return nil
    }

    /// An artist or genre in the library that matches the request, if any.
    static func resolveGroup(_ search: INMediaSearch) -> INMediaItem? {
        let library = MusicLibraryManager.shared
        let playable = library.songs.filter(EchoSiriPlayback.isPlayable)
        let artistQueries = [search.artistName, search.mediaName].compactMap { $0 }.filter { !$0.isEmpty && !isGenericMusic($0) }
        for query in artistQueries {
            let best = Dictionary(grouping: playable, by: \.artist)
                .filter { $0.key.count >= 2 }
                .map { (artist: $0.key, score: EchoSiriMatcher.score(candidate: $0.key, query: query)) }
                .filter { $0.score >= 650 }
                .max { $0.score < $1.score }
            if let best { return item(for: artistPrefix + best.artist) }
        }
        let genreQueries = (search.genreNames ?? []) + [search.mediaName].compactMap { $0 }
        for query in genreQueries where !query.isEmpty && !isGenericMusic(query) {
            let genres = Set(playable.compactMap(\.genre).filter { $0.count >= 3 })
            if let genre = genres
                .map({ (genre: $0, score: EchoSiriMatcher.score(candidate: $0, query: query)) })
                .filter({ $0.score >= 700 })
                .max(by: { $0.score < $1.score })?.genre {
                return item(for: genrePrefix + genre)
            }
        }
        return nil
    }

    /// Starts playback for a pick; false when nothing playable matched.
    static func play(identifier: String, shuffled: Bool) -> Bool {
        do {
            if identifier.hasPrefix(artistPrefix) || identifier.hasPrefix(genrePrefix) {
                let library = MusicLibraryManager.shared
                let isArtist = identifier.hasPrefix(artistPrefix)
                let value = String(identifier.dropFirst(isArtist ? artistPrefix.count : genrePrefix.count))
                let songs = library.songs.filter {
                    EchoSiriPlayback.isPlayable($0) && (isArtist ? $0.artist == value : $0.genre == value)
                }
                let ranked = RecommendationManager.shared.recommendations(
                    from: songs, favoriteSongIDs: library.favoriteSongIDs, limit: songs.count
                )
                try EchoSiriPlayback.play(shuffled ? songs.shuffled() : (ranked.isEmpty ? songs : ranked))
            } else {
                try EchoSiriPlayback.playForYou(shuffled: shuffled)
            }
            return true
        } catch {
            return false
        }
    }
}
