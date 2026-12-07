import Foundation
import UIKit


// MARK: - Encoding Gate

private actor FetchEncodingGate {

    static let shared =
        FetchEncodingGate()


    private var busy =
        false


    private var waiters:
        [
            CheckedContinuation<
                Void,
                Never
            >
        ] = []


    func acquire()
        async {

        if !busy {

            busy =
                true

            return
        }


        await withCheckedContinuation {
            continuation in


            waiters.append(
                continuation
            )
        }
    }


    func release() {

        if waiters.isEmpty {

            busy =
                false


        } else {

            let next =
                waiters.removeFirst()


            next.resume()
        }
    }
}


// MARK: - Fetch Manager

@MainActor
@Observable
final class FetchManager {

    static let shared =
        FetchManager()


    private(set) var items:
        [FetchItem] = []


    private var running =
        false


    private var restoredBackgroundIDs:
        Set<UUID> = []


    private var backgroundRecoveryRunning =
        false


    private init() {

        FetchDownloadEngine.shared
            .progressObserver = {
                [weak self]
                id,
                progress in


                Task {
                    @MainActor in


                    self?
                        .updateRestoredBackgroundProgress(
                            id:
                                id,

                            progress:
                                progress
                        )
                }
            }


        FetchDownloadEngine.shared
            .completionObserver = {
                [weak self]
                record in


                Task {
                    @MainActor in


                    self?
                        .backgroundTransferFinished(
                            record
                        )
                }
            }
    }


    // MARK: - Spotify URL

    func addSpotifyURL(
        _ string: String
    ) {

        guard let reference =
            SpotifyURLParser.parse(
                string
            )

        else {

            return
        }


        let item =
            FetchItem(
                spotifyURL:
                    reference.url,

                title:
                    defaultTitle(
                        for:
                            reference.type
                    ),

                artist:
                    "Spotify"
            )


        items.append(
            item
        )


        startIfNeeded()
    }


    // MARK: - Authorized Apify Match

    func addAuthorizedMatch(
        track: SpotifyTrack,
        youtubeResult: YouTubeSearchResult
    ) {

        let item =
            FetchItem(
                spotifyURL:
                    track.spotifyURL,

                title:
                    track.name,

                artist:
                    track.artist,

                album:
                    track.album,

                artworkURL:
                    track.artworkURL,

                youtubeURL:
                    youtubeResult.videoURL,

                permissionConfirmed:
                    true
            )


        items.append(
            item
        )


        startIfNeeded()
    }


    // MARK: - Playlist From Spotify

    func preparePlaylist(
        _ playlist: SpotifyPlaylist
    ) async throws {

        let tracks =
            try await
            SpotifyAPI.shared
                .getPlaylistTracks(
                    playlistID:
                        playlist.id
                )


        await preparePlaylistTracks(
            tracks,
            group: .spotify(playlist)
        )
    }


    // MARK: - Already Loaded Playlist Tracks

    func preparePlaylistTracks(
        _ tracks: [SpotifyTrack],
        destinationPlaylistID: UUID? = nil,
        destinationPositions: [Int]? = nil,
        group: FetchGroup? = nil
    ) async {

        guard !tracks.isEmpty else {

            return
        }


        for (offset, track) in
            tracks.enumerated() {

            let position =
                destinationPositions
                    .flatMap { positions in

                        positions.indices
                            .contains(offset)
                        ? positions[offset]
                        : nil
                    }
                ?? offset

            await preparePlaylistTrack(
                track,
                destinationPlaylistID:
                    destinationPlaylistID,
                destinationPosition:
                    position
            )
        }

        if let group = group ?? destinationPlaylistID.flatMap(FetchGroup.libraryPlaylist) {
            assign(group, toItemsFrom: Set(tracks.map(\.spotifyURL)))
        }


        startIfNeeded()
    }


    // MARK: - Prepare Individual Playlist Track

    private func preparePlaylistTrack(
        _ track: SpotifyTrack,
        destinationPlaylistID: UUID?,
        destinationPosition: Int
    ) async {

        if let existingItem =
            items.first(
                where: {
                item in


                guard
                    item.spotifyURL ==
                        track.spotifyURL
                else {

                    return false
                }


                switch item.status {

                case .queued,
                     .preparing,
                     .downloading,
                     .processing:

                    return true


                case .completed,
                     .failed:

                    return false
                }
                }
            ) {

            if let destinationPlaylistID {

                existingItem
                    .destinationPlaylistPositions[
                        destinationPlaylistID
                    ] = destinationPosition
            }

            print(
                "Playlist track already in Fetch:",
                track.name
            )

            return
        }


        do {

            switch
                ApifySettings.shared
                    .downloadMethod {

            // MARK: Apify

            case .youtube:

                let results =
                    try await
                    YouTubeAPI.shared
                        .search(
                            title:
                                track.name,

                            artist:
                                track.artist,

                            maxResults:
                                1
                        )


                guard let result =
                    results.first

                else {

                    print(
                        "No YouTube result for playlist track:",
                        track.name
                    )

                    return
                }


                items.append(
                    FetchItem(
                        spotifyURL:
                            track.spotifyURL,

                        title:
                            track.name,

                        artist:
                            track.artist,

                        album:
                            track.album,

                        artworkURL:
                            track.artworkURL,

                        youtubeURL:
                            result.videoURL,

                        permissionConfirmed:
                            true,

                        destinationPlaylistPositions:
                            destinationPlaylistID.map {
                                [$0: destinationPosition]
                            } ?? [:]
                    )
                )


            // MARK: yt-dlp

            case .spotify:

                items.append(
                    FetchItem(
                        spotifyURL:
                            track.spotifyURL,

                        title:
                            track.name,

                        artist:
                            track.artist,

                        album:
                            track.album,

                        artworkURL:
                            track.artworkURL,

                        youtubeURL:
                            nil,

                        permissionConfirmed:
                            true,

                        destinationPlaylistPositions:
                            destinationPlaylistID.map {
                                [$0: destinationPosition]
                            } ?? [:]
                    )
                )
            }


        } catch {

            print(
                "Playlist track failed:",
                track.name,
                error
            )
        }
    }


    // MARK: - Prepared Item

    func addPreparedItem(
        _ item: FetchItem
    ) {

        // Choices made in the download sheet for songs from elsewhere.
        if item.mornyeTrack == nil, let choice = FetchDownloadChoice.current {
            choice.apply(to: item)
        }
        if let songID = FetchReplacement.songID {
            item.replacesSongID = songID
        }

        items.append(
            item
        )


        startIfNeeded()
    }


    // MARK: - Add Track

    func add(
        _ track: SpotifyTrack
    ) {

        items.append(
            FetchItem(
                spotifyURL:
                    track.spotifyURL,

                title:
                    track.name,

                artist:
                    track.artist,

                album:
                    track.album,

                artworkURL:
                    track.artworkURL
            )
        )


        startIfNeeded()
    }


    // MARK: - Add Playlist

    func add(
        _ playlist: SpotifyPlaylist
    ) {

        items.append(
            FetchItem(
                spotifyURL:
                    playlist.spotifyURL,

                title:
                    playlist.name,

                artist:
                    "\(playlist.trackCount) songs",

                artworkURL:
                    playlist.artworkURL
            )
        )


        startIfNeeded()
    }


    // MARK: - Authorized yt-dlp Track

    func addAuthorizedSpotifyTrack(
        _ track: SpotifyTrack
    ) {

        addPreparedItem(
            FetchItem(
                spotifyURL:
                    track.spotifyURL,

                title:
                    track.name,

                artist:
                    track.artist,

                album:
                    track.album,

                artworkURL:
                    track.artworkURL,

                youtubeURL:
                    nil,

                permissionConfirmed:
                    true
            )
        )


        startIfNeeded()
    }


    // MARK: - Remove

    func remove(
        _ item: FetchItem
    ) {

        if let mornyeID = item.mornyeQueueID {
            item.mornyeQueueID = nil
            MornyeDownloader.shared.cancel(mornyeID)
        }

        switch item.status {

        case .failed,
             .completed:

            FetchDownloadEngine.shared
                .removeRecords(
                    spotifyURL:
                        item.spotifyURL,

                    title:
                        item.title
                )


        default:

            break
        }


        items.removeAll {

            $0.id ==
                item.id
        }
    }


    // MARK: - Clear

    func clearCompleted() {

        let removableItems =
            items.filter {
                item in


                switch item.status {

                case .completed,
                     .failed:

                    return true


                default:

                    return false
                }
            }


        for item in removableItems {

            FetchDownloadEngine.shared
                .removeRecords(
                    spotifyURL:
                        item.spotifyURL,

                    title:
                        item.title
                )
        }


        items.removeAll {
            item in


            switch item.status {

            case .completed,
                 .failed:

                return true


            default:

                return false
            }
        }
    }


    // MARK: - Groups and Retry

    /// Removes several songs at once, such as a whole album.
    func remove(_ removed: [FetchItem]) {
        for item in removed { remove(item) }
    }

    /// Puts a failed song back in the queue with a fresh retry budget.
    func retry(_ item: FetchItem) {
        guard item.queueState == .failed else { return }
        FetchDownloadEngine.shared.removeRecords(spotifyURL: item.spotifyURL, title: item.title)
        item.resetAutomaticRetries()
        item.status = .queued
        startIfNeeded()
    }

    func retry(_ failed: [FetchItem]) {
        for item in failed { retry(item) }
    }


    // MARK: - Queue

    private func startIfNeeded() {

        guard !running else {

            return
        }


        guard hasQueuedItems else {

            return
        }


        running =
            true

        // Keeps resolving, downloading and MP3 encoding going on the Home Screen.
        FetchContinuedProcessing.shared.begin()

        Task {

            await processQueue()


            running =
                false


            if hasQueuedItems {

                startIfNeeded()
            } else {

                FetchContinuedProcessing.shared.finish()
            }
        }
    }


    private var hasQueuedItems:
        Bool {

        items.contains {
            item in


            if case .queued =
                item.status {

                return true
            }


            return false
        }
    }


    // MARK: - Parallel Queue

    /// How many songs download at the same time (Settings → Developer, 1–10, default 5).
    /// yt-dlp itself still runs one request at a time on its Python executor and MP3
    /// encoding goes through FetchEncodingGate; downloads overlap with both.
    nonisolated static let parallelDownloadsKey = "developerParallelDownloads"
    nonisolated static let defaultParallelDownloads = 5

    nonisolated static var parallelDownloads: Int {
        let stored = UserDefaults.standard.object(forKey: parallelDownloadsKey) as? Int ?? defaultParallelDownloads
        return min(10, max(1, stored))
    }

    private func processQueue()
        async {

        let workers = Self.parallelDownloads
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<workers {
                group.addTask { @MainActor in
                    await self.runWorker()
                }
            }
        }
    }

    private func runWorker()
        async {

        while let next =
            claimNextQueuedItem() {

            if next.automaticRetryCount > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
            guard items.contains(where: { $0.id == next.id }) else { continue }
            await process(next)
        }
    }


    private func claimNextQueuedItem()
        -> FetchItem? {

        guard let next =
            items.first(
                where: {
                    item in


                    if case .queued =
                        item.status {

                        return true
                    }


                    return false
                }
            )

        else {

            return nil
        }


        next.status =
            .preparing(
                0.01
            )


        return next
    }


    // MARK: - Process

    private func process(
        _ item: FetchItem
    ) async {

        let started = Date()
        FetchTimeEstimate.shared.started(item.id, at: started)
        defer { FetchTimeEstimate.shared.ended(item.id, success: item.status == .completed) }

        item.status =
            .preparing(
                0.01
            )


        do {

            // Echo picked in the download choices always means yt-dlp.
            let method: ApifyDownloadMethod =
                item.usesEchoDownloader
                ? .spotify
                : ApifySettings.shared
                    .downloadMethod


            let downloadResult:
                FetchAudioResult

            /// What a repository source said the file is ("" when it said nothing); nil for other downloads.
            var sourcedFormat: String?


            item.status =
                .preparing(
                    0.03
                )


            // MARK: Repository sources
            //
            // A song picked in a source, or found by an audio source the
            // user added, is downloaded from there; otherwise as before.

            if let sourced =
                try await sourcedAudio(
                    for: item
                ) {

                downloadResult =
                    sourced

                sourcedFormat =
                    sourced.suggestedFileName
                        .map { URL(fileURLWithPath: $0).pathExtension }
                        ?? ""

            } else {

                switch method {

                // MARK: Apify

                case .youtube:

                    guard let youtubeURL =
                        item.youtubeURL

                    else {

                        throw ApifyDownloadError
                            .invalidURL
                    }


                    item.status =
                        .preparing(
                            0.05
                        )


                    let result =
                        try await
                        ApifyAudioSource.shared
                            .resolveMP3(
                                youtubeURL:
                                    youtubeURL,

                                permissionConfirmed:
                                    item.permissionConfirmed
                            )


                    downloadResult =
                        FetchAudioResult(
                            downloadURL:
                                result.downloadURL,

                            suggestedFileName:
                                makeTemporaryApifyName(
                                    item:
                                        item
                                )
                        )


                // MARK: yt-dlp

                case .spotify:

                    item.status =
                        .preparing(
                            0.05
                        )


                    downloadResult =
                        try await
                        YTDLPAudioSource.shared
                            .resolve(
                                item:
                                    item
                            )
                }
            }


            // MARK: - Download Starts
            //
            // Switch immediately to Downloading.
            // The download engine may still perform
            // its tiny range-support probe first.

            item.status =
                .downloading(
                    max(0.70, item.status.progress ?? 0)
                )


            // An extension that wrote the file itself already downloaded it.
            var downloadedFile: URL
            if downloadResult.downloadURL.isFileURL {
                downloadedFile = downloadResult.downloadURL
                item.status = .downloading(max(0.90, item.status.progress ?? 0))
            } else {
                downloadedFile =
                    try await
                    FetchDownloadEngine.shared
                        .download(
                            item:
                                item,

                            result:
                                downloadResult
                        ) {
                            localProgress in


                            let overall =
                                0.70
                                +
                                (
                                    localProgress
                                    *
                                    0.20
                                )


                            item.status =
                                .downloading(
                                    overall
                                )
                        }
            }


            // A source's file is judged by its contents, not its name:
            // HTML or an error instead of audio fails with the reason, and
            // a FLAC served as .m4a is processed (and labelled) as FLAC.
            if let claimed = sourcedFormat {
                let checked = try FetchAudioSniffer.verify(downloadedFile, claimed: claimed)
                if checked != downloadedFile {
                    FetchDownloadEngine.shared.moveSource(from: downloadedFile, to: checked)
                    downloadedFile = checked
                }
            }


            item.status =
                .processing(
                    0.90
                )


            // MARK: - Single Encoder Gate

            await FetchEncodingGate.shared
                .acquire()


            let processedAudio:
                FetchProcessedAudio


            do {

                processedAudio =
                    try await
                    FetchAudioProcessor.shared
                        .process(
                            sourceURL:
                                downloadedFile,

                            item:
                                item,

                            quality:
                                item.outputQuality
                                    ?? FetchSettings.shared
                                    .quality
                        ) {
                            localProgress in


                            let overall =
                                0.94
                                +
                                (
                                    localProgress
                                    *
                                    0.09
                                )


                            item.status =
                                .processing(
                                    min(
                                        overall,
                                        0.99
                                    )
                                )
                        }


                await FetchEncodingGate.shared
                    .release()


            } catch {

                await FetchEncodingGate.shared
                    .release()


                throw error
            }


            // MARK: - Remove Temporary Source

            if downloadedFile !=
                processedAudio.fileURL {

                FetchDownloadEngine.shared
                    .markSourceConsumed(
                        downloadedFile
                    )
                if downloadResult.downloadURL.isFileURL {
                    try? FileManager.default.removeItem(at: downloadedFile)
                }
            }


            // MARK: - Library

            item.status =
                .processing(
                    0.99
                )


            let addedSong =
                MusicLibraryManager.shared
                .addProcessedFetch(
                    fileURL:
                        processedAudio.fileURL,

                    title:
                        processedAudio.title,

                    artist:
                        processedAudio.artist,

                    album:
                        processedAudio.album,

                    coverData:
                        processedAudio.artworkData,

                    reuseExistingDuplicate:
                        !item.destinationPlaylistPositions
                            .isEmpty || !item.destinationAlbums.isEmpty,

                    replacingSongID:
                        item.replacesSongID
                )

            if let addedSong {

                MusicLibraryManager.shared.storeEmbeddedLyrics(processedAudio.lyrics, for: addedSong)
                keepMotionArtwork(of: item, for: addedSong)

                for album in item.destinationAlbums {
                    MusicLibraryManager.shared.addSongs([addedSong.id], toAlbum: album)
                }

                for (playlistID, position) in
                    item.destinationPlaylistPositions {

                    MusicLibraryManager.shared
                        .addSong(
                            addedSong,
                            toPlaylistID: playlistID,
                            at: position
                        )
                }
            }


            item.status =
                .processing(
                    0.999
                )


            NotificationCenter.default
                .post(
                    name:
                        .echoFetchCompleted,

                    object:
                        nil
                )


            item.status =
                .completed


            print(
                "FETCH COMPLETE:",
                processedAudio.title
            )


        } catch {
            if retryAutomatically(item, after: error) { return }

            item.status =
                .failed(
                    error.localizedDescription
                )


            print(
                "FETCH FAILED:",
                item.title,
                error
            )
        }
    }


    /// Audio from a repository source: the song's own (picked in a source's
    /// search), else the first enabled audio source with a match.
    ///
    /// A song from an installed extension is resolved again for every
    /// attempt (links are often temporary), and fails with the exact reason
    /// when the extension may not or cannot provide it.
    private func sourcedAudio(
        for item: FetchItem
    ) async throws -> FetchAudioResult? {

        if let track = item.mornyeTrack, !item.usesEchoDownloader {
            return try await mornyeAudio(track, for: item)
        }

        var url = item.sourceAudioURL
        var format = item.sourceAudioFormat
        var headers = item.sourceAudioHeaders

        if let extensionID = item.sourceExtensionID,
           let trackID = item.sourceTrackID {
            guard let installed = SourceRepositoryStore.shared.installedExtension(extensionID) else {
                throw ExtensionDownloadError.unavailable(.unavailable)
            }
            let preparedContext: [String: Any] = [
                "host_track": [
                    "id": trackID,
                    "name": item.title,
                    "artists": item.artist,
                    "album_name": item.album ?? ""
                ]
            ]
            let audio = try await ExtensionHost.shared.resolveDownload(
                trackID, in: installed, preparedContext: preparedContext
            )
            url = audio.url
            format = audio.format
            headers = audio.headers
        }

        // MARK: Mornye as the downloader
        //
        // When a Mornye source is chosen as Fetch's downloader, Mornye looks
        // the song up there and downloads it; if it cannot, yt-dlp does.
        let mornyeService: String? = {
            if item.usesEchoDownloader { return nil }
            if let chosen = item.mornyeService { return chosen }
            if case .mornye(let service) = FetchDownloader.current { return service }
            return nil
        }()
        if url == nil, item.sourceExtensionID == nil, MornyePresenter.isIncluded,
           let service = mornyeService {
            do {
                let track = await MornyeDownloader.shared.matchTrack(
                    title: item.title,
                    artist: item.artist,
                    album: item.album,
                    spotifyURL: item.spotifyURL,
                    coverURL: item.artworkURL,
                    service: service
                )
                try Task.checkCancellation()
                item.mornyeService = service
                return try await mornyeAudio(track, for: item)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                print("Mornye could not download \(item.title), using yt-dlp:", error.localizedDescription)
                item.mornyeService = nil
                item.status = .preparing(0.04)
            }
        }

        if url == nil,
           let found = await SourceRepositoryStore.shared
               .findAudio(
                   title: item.title,
                   artist: item.artist,
                   album: item.album
               ) {
            url = found.audioURL
            format = found.format
            headers = found.audioHeaders
            if item.artworkURL == nil { item.artworkURL = found.artworkURL }
        }

        guard let url else { return nil }

        FetchDownloadEngine.setHeaders(headers, for: url)

        // Only a hint for the temporary name: the contents decide afterwards.
        var ext = (format ?? url.pathExtension)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        if FetchAudioSniffer.Format(fileExtension: ext) == nil { ext = "" }

        return FetchAudioResult(
            downloadURL: url,
            suggestedFileName: "\(UUID().uuidString)-source.\(ext.isEmpty ? "m4a" : ext)",
            headers: headers
        )
    }


    /// A song found in Mornye: Mornye downloads it into a temporary folder
    /// (with its own sources and settings), then Fetch processes the file.
    private func mornyeAudio(_ track: String, for item: FetchItem) async throws -> FetchAudioResult {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MornyeDownloads", isDirectory: true)
        defer {
            item.mornyeQueueID = nil
            item.waitsForVerification = false
        }
        let downloaded = try await MornyeDownloader.shared.download(
            track: track,
            service: item.mornyeService,
            quality: item.mornyeQuality,
            into: folder,
            started: { [weak item] id in
                guard let item else { return }
                item.mornyeQueueID = id
            },
            progress: { [weak item] progress in
                guard let item, item.activity == .active else { return }
                let verifying = progress.stage == "verifying"
                if item.waitsForVerification != verifying { item.waitsForVerification = verifying }
                switch progress.stage {
                case "queued", "verifying":
                    item.status = .preparing(max(0.05, item.status.progress ?? 0))
                default:
                    // Mornye's download is most of the work: 5–88 %.
                    let overall = 0.05 + 0.83 * progress.fraction
                    item.status = .downloading(max(overall, item.status.progress ?? 0))
                }
            }
        )
        let file = downloaded.url
        // Removed from the list while Mornye was still finishing.
        guard items.contains(where: { $0.id == item.id }) else {
            try? FileManager.default.removeItem(at: file)
            throw CancellationError()
        }
        if let lyrics = downloaded.lyrics { item.embeddedLyrics = lyrics }
        if let motion = downloaded.motionArtwork {
            item.motionArtworkURL = motion
            item.motionArtworkRatio = downloaded.motionRatio
        }
        return FetchAudioResult(downloadURL: file, suggestedFileName: file.lastPathComponent)
    }


    /// Moves the animated cover the source handed over into Echo's own store.
    private func keepMotionArtwork(of item: FetchItem, for song: Song) {
        guard let url = item.motionArtworkURL else { return }
        item.motionArtworkURL = nil
        MotionArtworkLibrary.shared.store(videoAt: url, ratio: item.motionArtworkRatio, for: song)
    }

    /// A retry resolves a fresh source URL and clears failed temporary records.
    /// The budget lives on the queue item and is carried into background records.
    private func retryAutomatically(_ item: FetchItem, after error: Error? = nil) -> Bool {
        // A source that may not or cannot provide the file does not change on a retry.
        switch error {
        case is FetchAudioSniffer.SniffError: return false
        // Mornye already retried with its own sources.
        case is MornyeDownloader.Failure, is CancellationError: return false
        case let error as ExtensionDownloadError:
            if case .failed = error {} else if error != .noLink { return false }
        default: break
        }
        guard !Task.isCancelled, items.contains(where: { $0.id == item.id }),
              item.consumeAutomaticRetry(after: error) else { return false }
        FetchDownloadEngine.shared.removeRecords(spotifyURL: item.spotifyURL, title: item.title)
        item.status = .queued
        startIfNeeded()
        return true
    }

    // MARK: - Apify Temp Filename

    private func makeTemporaryApifyName(
        item: FetchItem
    ) -> String {

        let illegal =
            CharacterSet(
                charactersIn:
                    "/\\:*?\"<>|"
            )


        let base =
            "\(item.title) - \(item.artist)"


        let cleaned =
            base
                .components(
                    separatedBy:
                        illegal
                )
                .joined(
                    separator:
                        ""
                )


        return
            "\(cleaned)-apify-source.mp3"
    }


    // MARK: - Default Title

    private func defaultTitle(
        for type: SpotifyContentType
    ) -> String {

        switch type {

        case .track:

            return "Spotify Track"


        case .album:

            return "Spotify Album"


        case .artist:

            return String(localized: "catalog_artist")

        case .playlist:

            return "Spotify Playlist"
        }
    }


    // MARK: - Background Recovery

    func restoreBackgroundDownloads()
        async {

        guard FetchBackgroundState.allowsFullSpeedWork

        else {

            return
        }


        guard !backgroundRecoveryRunning

        else {

            return
        }


        backgroundRecoveryRunning =
            true


        defer {

            backgroundRecoveryRunning =
                false
        }


        let records =
            FetchDownloadEngine.shared
                .recoveryRecords()


        for record in records {

            if restoredBackgroundIDs
                .contains(
                    record.id
                ) {

                continue
            }


            guard let item =
                makeRecoveredItem(
                    from:
                        record
                )

            else {

                continue
            }


            restoredBackgroundIDs.insert(
                record.id
            )


            items.append(
                item
            )


            if let error =
                record.errorMessage {

                if retryAutomatically(item) { continue }

                item.status =
                    .failed(
                        error
                    )


                continue
            }


            if
                record.completed,

                let path =
                    record.localFilePath {

                let source =
                    URL(
                        fileURLWithPath:
                            path
                    )


                guard FileManager.default
                    .fileExists(
                        atPath:
                            source.path
                    )

                else {

                    if retryAutomatically(item) { continue }
                    item.status =
                        .failed(
                            "Downloaded source file is missing."
                        )


                    continue
                }


                item.status =
                    .processing(
                        0.94
                    )


                await processRecoveredSource(
                    source,

                    item:
                        item,

                    recordID:
                        record.id
                )


            } else {

                item.status =
                    .downloading(
                        0.06
                    )
            }
        }
    }


    // MARK: - Restored Progress

    private func updateRestoredBackgroundProgress(
        id: UUID,
        progress: Double
    ) {

        guard
            let record =
                FetchDownloadEngine.shared
                    .recoveryRecords()
                    .first(
                        where: {

                            $0.id ==
                                id
                        }
                    )

        else {

            return
        }


        guard let item =
            findRecoveredItem(
                record:
                    record
            )

        else {

            return
        }


        let overall =
            0.06
            +
            (
                progress
                *
                0.88
            )


        item.status =
            .downloading(
                overall
            )
    }


    // MARK: - Background Transfer Finished

    private func backgroundTransferFinished(
        _ record: BackgroundFetchRecord
    ) {

        guard FetchBackgroundState.allowsFullSpeedWork

        else {

            return
        }


        guard let path =
            record.localFilePath

        else {

            return
        }


        let source =
            URL(
                fileURLWithPath:
                    path
            )


        let item:
            FetchItem


        if let existing =
            findRecoveredItem(
                record:
                    record
            ) {

            item =
                existing


        } else {

            guard let created =
                makeRecoveredItem(
                    from:
                        record
                )

            else {

                return
            }


            restoredBackgroundIDs.insert(
                record.id
            )


            items.append(
                created
            )


            item =
                created
        }


        item.status =
            .processing(
                0.94
            )


        Task {

            await processRecoveredSource(
                source,

                item:
                    item,

                recordID:
                    record.id
            )
        }
    }


    // MARK: - Recovered Source Processing

    private func processRecoveredSource(
        _ sourceURL: URL,
        item: FetchItem,
        recordID: UUID
    ) async {

        do {

            guard FileManager.default
                .fileExists(
                    atPath:
                        sourceURL.path
                )

            else {

                throw NSError(
                    domain:
                        "Echo.Fetch",

                    code:
                        404,

                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Downloaded source file is missing."
                    ]
                )
            }


            await FetchEncodingGate.shared
                .acquire()


            let processed:
                FetchProcessedAudio


            do {

                processed =
                    try await
                    FetchAudioProcessor.shared
                        .process(
                            sourceURL:
                                sourceURL,

                            item:
                                item,

                            quality:
                                item.outputQuality
                                    ?? FetchSettings.shared
                                    .quality
                        ) {
                            progress in


                            let overall =
                                0.94
                                +
                                (
                                    progress
                                    *
                                    0.05
                                )


                            item.status =
                                .processing(
                                    min(
                                        overall,
                                        0.99
                                    )
                                )
                        }


                await FetchEncodingGate.shared
                    .release()


            } catch {

                await FetchEncodingGate.shared
                    .release()


                throw error
            }


            item.status =
                .processing(
                    0.992
                )


            let addedSong =
                MusicLibraryManager.shared
                .addProcessedFetch(
                    fileURL:
                        processed.fileURL,

                    title:
                        processed.title,

                    artist:
                        processed.artist,

                    album:
                        processed.album,

                    coverData:
                        processed.artworkData,

                    reuseExistingDuplicate:
                        !item.destinationPlaylistPositions
                            .isEmpty || !item.destinationAlbums.isEmpty,

                    replacingSongID:
                        item.replacesSongID
                )

            if let addedSong {

                MusicLibraryManager.shared.storeEmbeddedLyrics(processed.lyrics, for: addedSong)
                keepMotionArtwork(of: item, for: addedSong)

                for album in item.destinationAlbums {
                    MusicLibraryManager.shared.addSongs([addedSong.id], toAlbum: album)
                }

                for (playlistID, position) in
                    item.destinationPlaylistPositions {

                    MusicLibraryManager.shared
                        .addSong(
                            addedSong,
                            toPlaylistID: playlistID,
                            at: position
                        )
                }
            }


            item.status =
                .processing(
                    0.998
                )


            FetchDownloadEngine.shared
                .markRecordConsumed(
                    id:
                        recordID
                )


            item.status =
                .completed


            NotificationCenter.default
                .post(
                    name:
                        .echoFetchCompleted,

                    object:
                        nil
                )


            print(
                "RECOVERED FETCH COMPLETE:",
                processed.title
            )


        } catch {
            if retryAutomatically(item, after: error) { return }

            item.status =
                .failed(
                    error.localizedDescription
                )


            print(
                "RECOVERED FETCH FAILED:",
                item.title,
                error
            )
        }
    }


    // MARK: - Make Recovered Item

    private func makeRecoveredItem(
        from record: BackgroundFetchRecord
    ) -> FetchItem? {

        guard let spotifyURL =
            URL(
                string:
                    record.spotifyURL
            )

        else {

            return nil
        }


        let artworkURL:
            URL?


        if let string =
            record.artworkURL {

            artworkURL =
                URL(
                    string:
                        string
                )


        } else {

            artworkURL =
                nil
        }


        let youtubeURL:
            URL?


        if let string =
            record.youtubeURL {

            youtubeURL =
                URL(
                    string:
                        string
                )


        } else {

            youtubeURL =
                nil
        }


        return FetchItem(
            spotifyURL:
                spotifyURL,

            title:
                record.title,

            artist:
                record.artist,

            album:
                record.album,

            artworkURL:
                artworkURL,

            youtubeURL:
                youtubeURL,

            permissionConfirmed:
                record.permissionConfirmed,

            destinationPlaylistPositions:
                record.destinationPlaylistPositions ?? [:],
            destinationAlbums: record.destinationAlbums ?? [],
            automaticRetryCount: record.automaticRetryCount ?? 0
        )
    }


    // MARK: - Find Recovered Item

    private func findRecoveredItem(
        record: BackgroundFetchRecord
    ) -> FetchItem? {

        items.first {

            $0.spotifyURL.absoluteString ==
                record.spotifyURL
            &&
            $0.title ==
                record.title
        }
    }
}
