import Foundation
import UIKit


// MARK: - Parallel Download Helpers

private struct ParallelDownloadProbe:
    Sendable {

    let totalBytes: Int64

    let response:
        HTTPURLResponse
}


private struct ParallelChunkResult:
    Sendable {

    let index: Int

    let fileURL: URL
}


private enum ParallelDownloadError:
    Error {

    case invalidProbe
    case invalidRangeResponse
    case invalidChunkLength
}


// MARK: - Live Parallel Progress

private actor ParallelByteProgress {

    private let totalBytes:
        Int64


    private var downloadedBytes:
        Int64 =
        0


    init(
        totalBytes: Int64
    ) {

        self.totalBytes =
            max(
                totalBytes,
                1
            )
    }


    func add(
        _ bytes: Int64
    ) {

        downloadedBytes +=
            max(
                bytes,
                0
            )
    }


    func fraction()
        -> Double {

        min(
            max(
                Double(
                    downloadedBytes
                )
                /
                Double(
                    totalBytes
                ),
                0
            ),
            1
        )
    }
}


// MARK: - Background Download Engine

final class FetchDownloadEngine:
    NSObject,
    URLSessionDownloadDelegate,
    URLSessionDelegate,
    @unchecked Sendable {

    // MARK: - Source Headers
    //
    // Some sources need headers (authentication) for their audio. They are
    // kept in memory only, never in the background records on disk.

    private static let headerLock = NSLock()
    private static var sourceHeaders: [String: [String: String]] = [:]

    static func setHeaders(_ headers: [String: String], for url: URL) {
        headerLock.lock(); defer { headerLock.unlock() }
        sourceHeaders[url.absoluteString] = headers.isEmpty ? nil : headers
    }

    static func applyHeaders(to request: inout URLRequest) {
        guard let url = request.url else { return }
        headerLock.lock()
        let headers = sourceHeaders[url.absoluteString] ?? [:]
        headerLock.unlock()
        for (name, value) in headers where name.lowercased() != "range" {
            request.setValue(value, forHTTPHeaderField: name)
        }
    }

    static let shared =
        FetchDownloadEngine()


    static let backgroundSessionIdentifier =
        "Echo.Fetch.BackgroundDownloads"


    private let recordsKey =
        "echo.fetch.background.records"


    // MARK: - Chunk Count

    private var parallelChunkCount:
        Int {

        let stored =
            UserDefaults.standard
                .integer(
                    forKey:
                        "developerMaxDownloadChunks"
                )


        if stored <=
            0 {

            return 4
        }


        return min(
            max(
                stored,
                1
            ),
            16
        )
    }


    // Tiny files don't benefit much.

    private let minimumParallelFileSize:
        Int64 =
        1_000_000


    private let stateLock =
        NSLock()


    private var continuations:
        [
            UUID:
                CheckedContinuation<
                    URL,
                    Error
                >
        ] = [:]


    private var progressHandlers:
        [
            UUID:
                @Sendable
                (Double) -> Void
        ] = [:]


    private var progressGates: [UUID: FetchProgressGate] = [:]

    private var claimedRecords:
        Set<UUID> = []

    /// Downloads waiting on the slow background session, so they can move to the fast
    /// downloader once Echo may work at full speed again. Guarded by `stateLock`.
    private var backgroundTransfers: [UUID: (task: URLSessionDownloadTask, url: URL, record: BackgroundFetchRecord)] = [:]
    private var acceleratingIDs: Set<UUID> = []
    /// Files whose server does not allow the fast downloader; they stay on the background session.
    private var fastPathUnavailable: Set<UUID> = []


    private var backgroundCompletionHandler:
        (() -> Void)?


    var progressObserver:
        (@Sendable (UUID, Double) -> Void)?


    var completionObserver:
        (@Sendable (BackgroundFetchRecord) -> Void)?


    // MARK: - Background Session

    private lazy var session:
        URLSession = {

        let configuration =
            URLSessionConfiguration
                .background(
                    withIdentifier:
                        Self.backgroundSessionIdentifier
                )


        configuration.isDiscretionary =
            false


        configuration.sessionSendsLaunchEvents =
            true


        configuration.waitsForConnectivity =
            true


        configuration.allowsCellularAccess =
            true


        configuration.timeoutIntervalForRequest =
            180


        configuration.timeoutIntervalForResource =
            24 * 60 * 60


        let queue =
            OperationQueue()


        queue.maxConcurrentOperationCount =
            1


        queue.name =
            "Echo.BackgroundDownloads"


        return URLSession(
            configuration:
                configuration,

            delegate:
                self,

            delegateQueue:
                queue
        )
    }()


    // MARK: - Foreground Parallel Session

    private lazy var parallelSession:
        URLSession = {

        let configuration =
            URLSessionConfiguration.default


        configuration.waitsForConnectivity =
            true


        configuration.allowsCellularAccess =
            true


        configuration.timeoutIntervalForRequest =
            180


        configuration.timeoutIntervalForResource =
            60 * 60


        configuration.httpMaximumConnectionsPerHost =
            16


        return URLSession(
            configuration:
                configuration
        )
    }()


    private override init() {

        super.init()
    }


    // MARK: - Prepare

    func prepare() {

        _ = session
    }


    // MARK: - Download

    @MainActor
    func download(
        item: FetchItem,
        result: FetchAudioResult,
        progress:
            @escaping
            @MainActor
            (Double) -> Void
    ) async throws -> URL {

        prepare()


        // Tell UI immediately that transfer setup
        // has begun.

        progress(
            0
        )


        let record =
            BackgroundFetchRecord(

                id:
                    UUID(),

                spotifyURL:
                    item.spotifyURL
                        .absoluteString,

                title:
                    item.title,

                artist:
                    item.artist,

                album:
                    item.album,

                artworkURL:
                    item.artworkURL?
                        .absoluteString,

                youtubeURL:
                    item.youtubeURL?
                        .absoluteString,

                permissionConfirmed:
                    item.permissionConfirmed,

                destinationPlaylistPositions:
                    item.destinationPlaylistPositions,

                destinationAlbums: item.destinationAlbums,

                automaticRetryCount: item.automaticRetryCount,

                suggestedFileName:
                    result.suggestedFileName,

                localFilePath:
                    nil,

                completed:
                    false,

                errorMessage:
                    nil
            )


        saveOrUpdate(
            record
        )


        // Try accelerated mode only while
        // app is active.

        if FetchBackgroundState.allowsFullSpeedWork {

            do {

                if let probe =
                    try await
                    probeParallelDownload(
                        url:
                            result.downloadURL
                    ),

                   probe.totalBytes >=
                    minimumParallelFileSize {

                    print(
                        "Echo parallel download:",
                        parallelChunkCount,
                        "chunks,",
                        probe.totalBytes,
                        "bytes"
                    )


                    return try await
                        downloadInParallel(
                            record:
                                record,

                            downloadURL:
                                result.downloadURL,

                            probe:
                                probe,

                            progress:
                                progress
                        )
                }


            } catch {

                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                print(
                    "Parallel download fallback:",
                    error.localizedDescription
                )
            }
        }


        // Fall back to background downloader.

        return try await
            startBackgroundDownload(
                record:
                    record,

                downloadURL:
                    result.downloadURL,

                progress:
                    progress
            )
    }


    // MARK: - Probe Range Support

    private func probeParallelDownload(
        url: URL
    ) async throws
        -> ParallelDownloadProbe? {

        var request =
            URLRequest(
                url:
                    url
            )


        request.timeoutInterval =
            30
        Self.applyHeaders(to: &request)


        request.setValue(
            "bytes=0-0",
            forHTTPHeaderField:
                "Range"
        )


        let (
            _,
            response
        ) =
            try await
            parallelSession
                .data(
                    for:
                        request
                )


        guard let http =
            response
                as?
                HTTPURLResponse
        else {

            return nil
        }


        guard http.statusCode ==
            206
        else {

            return nil
        }


        guard
            let contentRange =
                http.value(
                    forHTTPHeaderField:
                        "Content-Range"
                ),

            let slashIndex =
                contentRange.lastIndex(
                    of:
                        "/"
                )

        else {

            return nil
        }


        let totalString =
            contentRange[
                contentRange.index(
                    after:
                        slashIndex
                )...
            ]


        guard
            let totalBytes =
                Int64(
                    totalString
                ),

            totalBytes >
                0

        else {

            return nil
        }


        return ParallelDownloadProbe(
            totalBytes:
                totalBytes,

            response:
                http
        )
    }


    // MARK: - Parallel Download

    @MainActor
    private func downloadInParallel(
        record originalRecord:
            BackgroundFetchRecord,

        downloadURL:
            URL,

        probe:
            ParallelDownloadProbe,

        progress:
            @escaping
            @MainActor
            (Double) -> Void

    ) async throws -> URL {

        try await FetchTransferWork.run {
            try await self.downloadParallelWorker(record: originalRecord, downloadURL: downloadURL,
                probe: probe, progress: progress)
        }
    }

    private func downloadParallelWorker(
        record originalRecord:
            BackgroundFetchRecord,

        downloadURL:
            URL,

        probe:
            ParallelDownloadProbe,

        progress:
            @escaping
            @MainActor
            (Double) -> Void

    ) async throws -> URL {

        let directory =
            try backgroundSourceDirectory()


        let partsDirectory =
            directory
                .appendingPathComponent(
                    "\(originalRecord.id.uuidString).parts",

                    isDirectory:
                        true
                )


        try? FileManager.default
            .removeItem(
                at:
                    partsDirectory
            )


        try FileManager.default
            .createDirectory(
                at:
                    partsDirectory,

                withIntermediateDirectories:
                    true
            )


        let extensionName =
            fileExtension(
                record:
                    originalRecord,

                response:
                    probe.response
            )


        let destination =
            directory
                .appendingPathComponent(
                    "\(originalRecord.id.uuidString).\(extensionName)"
                )


        try? FileManager.default
            .removeItem(
                at:
                    destination
            )


        let totalBytes =
            probe.totalBytes


        let chunkCount =
            min(
                parallelChunkCount,

                max(
                    1,
                    Int(
                        totalBytes
                    )
                )
            )


        let baseChunkSize =
            totalBytes
            /
            Int64(
                chunkCount
            )


        var ranges:
            [
                (
                    index: Int,
                    start: Int64,
                    end: Int64,
                    expected: Int64
                )
            ] = []


        for index in
            0..<chunkCount {

            let start =
                Int64(
                    index
                )
                *
                baseChunkSize


            let end:
                Int64


            if index ==
                chunkCount - 1 {

                end =
                    totalBytes - 1


            } else {

                end =
                    start
                    +
                    baseChunkSize
                    -
                    1
            }


            ranges.append(
                (
                    index:
                        index,

                    start:
                        start,

                    end:
                        end,

                    expected:
                        end - start + 1
                )
            )
        }


        do {

            var chunkResults:
                [ParallelChunkResult] =
                []


            let byteProgress =
                ParallelByteProgress(
                    totalBytes:
                        totalBytes
                )


            // Publish progress at most five times per second.
            // Enough for smooth progress without
            // spamming the main actor.

            let liveProgressTask =
                Task {
                    @MainActor in


                    var lastValue = -1.0
                    while !Task.isCancelled {

                        let value =
                            await byteProgress
                                .fraction()


                        guard !Task.isCancelled else { return }
                        if value != lastValue {
                            lastValue = value
                            self.emitParallelProgress(id: originalRecord.id, value: value, progress: progress)
                        }
                        try? await
                            Task.sleep(
                                for:
                                    .milliseconds(
                                        200
                                    )
                            )
                    }
                }


            defer {

                liveProgressTask
                    .cancel()
            }


            try await withThrowingTaskGroup(
                of:
                    ParallelChunkResult.self
            ) {
                group in


                for range in
                    ranges {

                    let partURL =
                        partsDirectory
                            .appendingPathComponent(
                                "\(range.index).part"
                            )


                    group.addTask {
                        [parallelSession]
                        in


                        var request =
                            URLRequest(
                                url:
                                    downloadURL
                            )


                        request.timeoutInterval =
                            180
                        Self.applyHeaders(to: &request)


                        request.setValue(
                            "bytes=\(range.start)-\(range.end)",
                            forHTTPHeaderField:
                                "Range"
                        )


                        // Stream this range instead
                        // of storing the entire chunk
                        // in memory.

                        let (
                            bytes,
                            response
                        ) =
                            try await
                            parallelSession
                                .bytes(
                                    for:
                                        request
                                )


                        guard
                            let http =
                                response
                                    as?
                                    HTTPURLResponse,

                            http.statusCode ==
                                206

                        else {

                            throw
                                ParallelDownloadError
                                    .invalidRangeResponse
                        }


                        let fileManager =
                            FileManager.default


                        if fileManager
                            .fileExists(
                                atPath:
                                    partURL.path
                            ) {

                            try fileManager
                                .removeItem(
                                    at:
                                        partURL
                                )
                        }


                        guard fileManager
                            .createFile(
                                atPath:
                                    partURL.path,

                                contents:
                                    nil
                            )
                        else {

                            throw
                                ParallelDownloadError
                                    .invalidChunkLength
                        }


                        let output =
                            try FileHandle(
                                forWritingTo:
                                    partURL
                            )


                        defer {

                            try? output
                                .close()
                        }


                        var buffer =
                            Data()


                        // 64 KB disk-write blocks.

                        buffer.reserveCapacity(
                            64 * 1024
                        )


                        var receivedBytes:
                            Int64 =
                            0


                        for try await byte
                            in bytes {

                            buffer.append(
                                byte
                            )


                            if buffer.count >=
                                64 * 1024 {

                                let count =
                                    Int64(
                                        buffer.count
                                    )


                                try output.write(
                                    contentsOf:
                                        buffer
                                )


                                receivedBytes +=
                                    count


                                await byteProgress
                                    .add(
                                        count
                                    )


                                buffer.removeAll(
                                    keepingCapacity:
                                        true
                                )
                            }
                        }


                        // Write remaining bytes.

                        if !buffer.isEmpty {

                            let count =
                                Int64(
                                    buffer.count
                                )


                            try output.write(
                                contentsOf:
                                    buffer
                            )


                            receivedBytes +=
                                count


                            await byteProgress
                                .add(
                                    count
                                )
                        }


                        guard receivedBytes ==
                            range.expected
                        else {

                            throw
                                ParallelDownloadError
                                    .invalidChunkLength
                        }


                        return
                            ParallelChunkResult(

                                index:
                                    range.index,

                                fileURL:
                                    partURL
                            )
                    }
                }


                for try await result
                    in group {

                    chunkResults.append(
                        result
                    )
                }
            }


            liveProgressTask
                .cancel()


            await emitParallelProgress(
                id:
                    originalRecord.id,

                value:
                    1,

                progress:
                    progress
            )


            guard chunkResults.count ==
                chunkCount
            else {

                throw
                    ParallelDownloadError
                        .invalidChunkLength
            }


            chunkResults.sort {

                $0.index <
                    $1.index
            }


            try FetchTransferWork.merge(parts: chunkResults.map(\.fileURL),
                destination: destination, expectedBytes: totalBytes)

            try? FileManager.default
                .removeItem(
                    at:
                        partsDirectory
                )


            var record =
                originalRecord


            record.localFilePath =
                destination.path


            record.completed =
                true


            record.errorMessage =
                nil


            saveOrUpdate(
                record
            )


            stateLock.lock()


            claimedRecords.insert(
                record.id
            )


            stateLock.unlock()


            await emitParallelProgress(
                id:
                    record.id,

                value:
                    1,

                progress:
                    progress
            )


            return destination


        } catch {

            try? FileManager.default
                .removeItem(
                    at:
                        partsDirectory
                )


            try? FileManager.default
                .removeItem(
                    at:
                        destination
                )


            throw error
        }
    }


    // MARK: - Parallel Progress

    @MainActor
    private func emitParallelProgress(
        id: UUID,
        value: Double,
        progress:
            @escaping
            @MainActor
            (Double) -> Void
    ) {

        let clamped =
            min(
                max(
                    value,
                    0
                ),
                1
            )


        progress(
            clamped
        )


        stateLock.lock()


        let observer =
            progressObserver


        stateLock.unlock()


        observer?(
            id,
            clamped
        )
    }


    // MARK: - Existing Background Download

    @MainActor
    private func startBackgroundDownload(
        record:
            BackgroundFetchRecord,

        downloadURL:
            URL,

        progress:
            @escaping
            @MainActor
            (Double) -> Void

    ) async throws -> URL {

        var request =
            URLRequest(
                url:
                    downloadURL
            )


        request.timeoutInterval =
            180
        Self.applyHeaders(to: &request)


        return try await
            withCheckedThrowingContinuation {
                continuation in


                stateLock.lock()


                continuations[
                    record.id
                ] =
                    continuation


                progressHandlers[
                    record.id
                ] = {
                    value in


                    Task {
                        @MainActor in


                        progress(
                            value
                        )
                    }
                }


                stateLock.unlock()


                let task =
                    session.downloadTask(
                        with:
                            request
                    )


                task.taskDescription =
                    record.id.uuidString

                stateLock.lock()
                backgroundTransfers[record.id] = (task, downloadURL, record)
                stateLock.unlock()

                task.resume()
            }
    }

    // MARK: - Move Back To The Fast Downloader

    /// A download that started while Echo could not work at full speed runs on the background
    /// session, which iOS throttles heavily. As soon as Echo is back on screen (or iOS grants
    /// background time), stop it and download the file again with the fast parallel downloader.
    @MainActor
    func accelerateBackgroundTransfers() {
        guard FetchBackgroundState.allowsFullSpeedWork else { return }
        stateLock.lock()
        let candidates = backgroundTransfers.filter { entry in
            continuations[entry.key] != nil && !claimedRecords.contains(entry.key)
                && !acceleratingIDs.contains(entry.key) && !fastPathUnavailable.contains(entry.key)
        }
        acceleratingIDs.formUnion(candidates.keys)
        stateLock.unlock()

        for (id, transfer) in candidates {
            // Detach the slow task first so its cancellation is not reported as a failed download.
            transfer.task.taskDescription = nil
            transfer.task.cancel()
            stateLock.lock()
            backgroundTransfers.removeValue(forKey: id)
            let handler = progressHandlers[id]
            stateLock.unlock()

            Task { @MainActor in
                defer {
                    self.stateLock.lock()
                    self.acceleratingIDs.remove(id)
                    self.stateLock.unlock()
                }
                do {
                    guard let probe = try await self.probeParallelDownload(url: transfer.url),
                          probe.totalBytes >= self.minimumParallelFileSize else { throw CancellationError() }
                    let file = try await self.downloadInParallel(record: transfer.record, downloadURL: transfer.url,
                                                                 probe: probe) { value in handler?(value) }
                    self.stateLock.lock()
                    let continuation = self.continuations.removeValue(forKey: id)
                    self.progressHandlers.removeValue(forKey: id)
                    self.stateLock.unlock()
                    continuation?.resume(returning: file)
                } catch {
                    // The fast path is unavailable for this file: start the background download again
                    // and do not interrupt it again.
                    self.stateLock.lock()
                    self.fastPathUnavailable.insert(id)
                    self.stateLock.unlock()
                    self.restartBackgroundTransfer(id: id, url: transfer.url, record: transfer.record)
                }
            }
        }
    }

    private func restartBackgroundTransfer(id: UUID, url: URL, record: BackgroundFetchRecord) {
        stateLock.lock()
        let stillWaiting = continuations[id] != nil
        stateLock.unlock()
        guard stillWaiting else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 180
        Self.applyHeaders(to: &request)
        let task = session.downloadTask(with: request)
        task.taskDescription = id.uuidString
        stateLock.lock()
        backgroundTransfers[id] = (task, url, record)
        stateLock.unlock()
        task.resume()
    }


    // MARK: - Background Progress

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {

        guard
            totalBytesExpectedToWrite >
                0,

            let id =
                recordID(
                    for:
                        downloadTask
                )

        else {

            return
        }


        let progress =
            min(
                max(
                    Double(
                        totalBytesWritten
                    )
                    /
                    Double(
                        totalBytesExpectedToWrite
                    ),
                    0
                ),
                1
            )


        stateLock.lock()
        var gate = progressGates[id] ?? FetchProgressGate()
        guard gate.publish(progress, at: ProcessInfo.processInfo.systemUptime) else {
            stateLock.unlock()
            return
        }
        progressGates[id] = gate

        let handler =
            progressHandlers[
                id
            ]


        let observer =
            progressObserver


        stateLock.unlock()


        handler?(
            progress
        )


        observer?(
            id,
            progress
        )
    }


    // MARK: - Background Download Finished

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {

        guard
            let id =
                recordID(
                    for:
                        downloadTask
                ),

            var record =
                record(
                    id:
                        id
                )

        else {

            return
        }


        do {

            guard
                let response =
                    downloadTask.response
                        as?
                        HTTPURLResponse,

                200..<300 ~=
                    response.statusCode

            else {

                throw FetchAudioSourceError
                    .invalidResponse
            }


            let directory =
                try backgroundSourceDirectory()


            let extensionName =
                fileExtension(
                    record:
                        record,

                    response:
                        response
                )


            let destination =
                directory
                    .appendingPathComponent(
                        "\(record.id.uuidString).\(extensionName)"
                    )


            if FileManager.default
                .fileExists(
                    atPath:
                        destination.path
                ) {

                try FileManager.default
                    .removeItem(
                        at:
                            destination
                    )
            }


            try FileManager.default
                .moveItem(
                    at:
                        location,

                    to:
                        destination
                )


            record.localFilePath =
                destination.path


            record.completed =
                true


            record.errorMessage =
                nil


            saveOrUpdate(
                record
            )


            let hasLiveDownload =
                hasLiveContinuation(
                    id:
                        record.id
                )


            if hasLiveDownload {

                if FetchBackgroundState.allowsFullSpeedWork {

                    resumeLiveContinuation(
                        record:
                            record
                    )
                }


            } else {

                completionObserver?(
                    record
                )
            }


        } catch {

            record.errorMessage =
                error.localizedDescription


            saveOrUpdate(
                record
            )


            failLiveContinuation(
                id:
                    id,

                error:
                    error
            )
        }
    }


    // MARK: - Background Task Failed

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {

        guard
            let error,

            let id =
                recordID(
                    for:
                        task
                )

        else {

            return
        }


        if var record =
            record(
                id:
                    id
            ) {

            record.errorMessage =
                error.localizedDescription


            saveOrUpdate(
                record
            )
        }


        failLiveContinuation(
            id:
                id,

            error:
                error
        )
    }


    // MARK: - Background Events

    func handleBackgroundEvents(
        identifier: String,
        completionHandler:
            @escaping
            () -> Void
    ) {

        guard identifier ==
            Self.backgroundSessionIdentifier

        else {

            completionHandler()

            return
        }


        prepare()


        stateLock.lock()


        backgroundCompletionHandler =
            completionHandler


        stateLock.unlock()
    }


    func urlSessionDidFinishEvents(
        forBackgroundURLSession session:
            URLSession
    ) {

        stateLock.lock()


        let handler =
            backgroundCompletionHandler


        backgroundCompletionHandler =
            nil


        stateLock.unlock()


        guard let handler else {

            return
        }


        DispatchQueue.main.async {

            handler()
        }
    }


    // MARK: - Foreground Resume

    func resumeLiveCompletedTransfers() {

        let completed =
            records()
                .filter {

                    $0.completed
                    &&
                    $0.localFilePath !=
                        nil
                    &&
                    $0.errorMessage ==
                        nil
                }


        for record in completed {

            if hasLiveContinuation(
                id:
                    record.id
            ) {

                resumeLiveContinuation(
                    record:
                        record
                )
            }
        }
    }


    // MARK: - Recovery After Relaunch

    func recoveryRecords()
        -> [BackgroundFetchRecord] {

        stateLock.lock()


        let liveIDs =
            Set(
                continuations.keys
            )


        let claimed =
            claimedRecords


        stateLock.unlock()


        return records()
            .filter {

                !liveIDs.contains(
                    $0.id
                )
                &&
                !claimed.contains(
                    $0.id
                )
            }
    }


    // MARK: - Remove Records

    func removeRecords(
        spotifyURL: URL,
        title: String
    ) {

        let matchingRecords =
            records()
                .filter {

                    $0.spotifyURL ==
                        spotifyURL.absoluteString
                    &&
                    $0.title ==
                        title
                }


        for record in matchingRecords {

            if let path =
                record.localFilePath {

                try? FileManager.default
                    .removeItem(
                        atPath:
                            path
                    )
            }


            removeRecord(
                id:
                    record.id
            )
        }
    }


    // MARK: - Consumed Source

    func markSourceConsumed(
        _ sourceURL: URL
    ) {

        let match =
            records()
                .first {

                    $0.localFilePath ==
                        sourceURL.path
                }


        guard let match else {

            return
        }


        if let path =
            match.localFilePath {

            try? FileManager.default
                .removeItem(
                    atPath:
                        path
                )
        }


        removeRecord(
            id:
                match.id
        )
    }


    /// A source file was renamed after its contents were checked (a FLAC
    /// served as .m4a, for example): its record follows it.
    func moveSource(
        from oldURL: URL,
        to newURL: URL
    ) {
        guard var match = records().first(where: { $0.localFilePath == oldURL.path }) else { return }
        match.localFilePath = newURL.path
        saveOrUpdate(match)
    }


    func markRecordConsumed(
        id: UUID
    ) {

        if
            let existing =
                record(
                    id:
                        id
                ),

            let path =
                existing.localFilePath {

            try? FileManager.default
                .removeItem(
                    atPath:
                        path
                )
        }


        removeRecord(
            id:
                id
        )
    }


    // MARK: - Live Continuation Check

    private func hasLiveContinuation(
        id: UUID
    ) -> Bool {

        stateLock.lock()


        defer {

            stateLock.unlock()
        }


        return continuations[
            id
        ] != nil
    }


    // MARK: - Resume Continuation

    private func resumeLiveContinuation(
        record: BackgroundFetchRecord
    ) {

        guard let path =
            record.localFilePath

        else {

            return
        }


        let url =
            URL(
                fileURLWithPath:
                    path
            )


        guard FileManager.default
            .fileExists(
                atPath:
                    url.path
            )

        else {

            return
        }


        stateLock.lock()


        guard
            !claimedRecords
                .contains(
                    record.id
                ),

            let continuation =
                continuations
                    .removeValue(
                        forKey:
                            record.id
                    )

        else {

            stateLock.unlock()

            return
        }


        claimedRecords.insert(
            record.id
        )


        progressHandlers
            .removeValue(
                forKey:
                    record.id
            )


        stateLock.unlock()


        continuation.resume(
            returning:
                url
        )
    }


    // MARK: - Fail Continuation

    private func failLiveContinuation(
        id: UUID,
        error: Error
    ) {

        stateLock.lock()


        let continuation =
            continuations
                .removeValue(
                    forKey:
                        id
                )


        progressHandlers
            .removeValue(
                forKey:
                    id
            )


        claimedRecords
            .remove(
                id
            )


        stateLock.unlock()


        continuation?
            .resume(
                throwing:
                    error
            )
    }


    // MARK: - Task Record ID

    private func recordID(
        for task: URLSessionTask
    ) -> UUID? {

        guard let description =
            task.taskDescription

        else {

            return nil
        }


        return UUID(
            uuidString:
                description
        )
    }


    // MARK: - Storage

    @MainActor
    func updateAlbumDestinations(for item: FetchItem) {
        // Also update transfers that already have a persistent background record.
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: recordsKey),
              var values = try? JSONDecoder().decode([BackgroundFetchRecord].self, from: data) else { return }
        for index in values.indices where values[index].spotifyURL == item.spotifyURL.absoluteString && values[index].title == item.title {
            values[index].mergeAlbumDestinations(item.destinationAlbums)
        }
        if let encoded = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(encoded, forKey: recordsKey)
        }
    }

    private func records()
        -> [BackgroundFetchRecord] {

        stateLock.lock()


        defer {

            stateLock.unlock()
        }


        guard
            let data =
                UserDefaults.standard
                    .data(
                        forKey:
                            recordsKey
                    ),

            let values =
                try? JSONDecoder()
                    .decode(
                        [BackgroundFetchRecord].self,

                        from:
                            data
                    )

        else {

            return []
        }


        return values
    }


    private func record(
        id: UUID
    ) -> BackgroundFetchRecord? {

        records()
            .first {

                $0.id ==
                    id
            }
    }


    private func saveOrUpdate(
        _ record: BackgroundFetchRecord
    ) {

        stateLock.lock()


        var values:
            [BackgroundFetchRecord]


        if
            let data =
                UserDefaults.standard
                    .data(
                        forKey:
                            recordsKey
                    ),

            let decoded =
                try? JSONDecoder()
                    .decode(
                        [BackgroundFetchRecord].self,

                        from:
                            data
                    ) {

            values =
                decoded


        } else {

            values =
                []
        }


        if let index =
            values.firstIndex(
                where: {

                    $0.id ==
                        record.id
                }
            ) {

            // Completion callbacks may carry an older snapshot of a running transfer.
            var merged = record
            merged.mergeAlbumDestinations(values[index].destinationAlbums ?? [])
            values[index] = merged


        } else {

            values.append(
                record
            )
        }


        if let data =
            try? JSONEncoder()
                .encode(
                    values
                ) {

            UserDefaults.standard
                .set(
                    data,

                    forKey:
                        recordsKey
                )
        }


        stateLock.unlock()
    }


    private func removeRecord(
        id: UUID
    ) {

        stateLock.lock()
        progressGates.removeValue(forKey: id)


        var values:
            [BackgroundFetchRecord] =
            []


        if
            let data =
                UserDefaults.standard
                    .data(
                        forKey:
                            recordsKey
                    ),

            let decoded =
                try? JSONDecoder()
                    .decode(
                        [BackgroundFetchRecord].self,

                        from:
                            data
                    ) {

            values =
                decoded
        }


        values.removeAll {

            $0.id ==
                id
        }


        if let data =
            try? JSONEncoder()
                .encode(
                    values
                ) {

            UserDefaults.standard
                .set(
                    data,

                    forKey:
                        recordsKey
                )
        }


        continuations
            .removeValue(
                forKey:
                    id
            )


        progressHandlers
            .removeValue(
                forKey:
                    id
            )


        claimedRecords
            .remove(
                id
            )


        stateLock.unlock()
    }


    // MARK: - Background Source Directory

    private func backgroundSourceDirectory()
        throws -> URL {

        let root =
            FileManager.default
                .urls(
                    for:
                        .applicationSupportDirectory,

                    in:
                        .userDomainMask
                )[0]


        let directory =
            root
                .appendingPathComponent(
                    "EchoBackgroundSources",

                    isDirectory:
                        true
                )


        try FileManager.default
            .createDirectory(
                at:
                    directory,

                withIntermediateDirectories:
                    true
            )


        return directory
    }


    // MARK: - File Extension

    private func fileExtension(
        record: BackgroundFetchRecord,
        response: HTTPURLResponse
    ) -> String {

        if let suggested =
            record.suggestedFileName {

            let ext =
                URL(
                    fileURLWithPath:
                        suggested
                )
                .pathExtension


            if !ext.isEmpty {

                return ext
            }
        }


        switch response.mimeType?
            .lowercased() {

        case "audio/mp4":

            return "m4a"


        case "video/mp4":

            return "mp4"


        case "audio/webm",
             "video/webm":

            return "webm"


        case "audio/mpeg":

            return "mp3"


        case "audio/aac":

            return "aac"


        case "audio/ogg":

            return "ogg"


        case "audio/opus":

            return "opus"


        default:

            return "audio"
        }
    }
}
