import Foundation

// MARK: - Settings

/// What the user filled in for an extension. Secrets go to the Keychain,
/// the rest to the extension's settings.json.
enum ExtensionSettings {
    static func isSecret(_ setting: ExtensionManifest.Setting) -> Bool {
        if setting.secret == true { return true }
        let key = setting.key.lowercased()
        return ["token", "password", "apikey", "api_key", "secret"].contains { key.contains($0) }
    }

    static func isToggle(_ setting: ExtensionManifest.Setting) -> Bool {
        ["toggle", "boolean", "bool", "switch"].contains(setting.type?.lowercased() ?? "")
    }

    /// The value as the user sees it (defaults included).
    static func value(_ setting: ExtensionManifest.Setting, extension id: String) -> String {
        if isSecret(setting) {
            if let stored = ExtensionSecrets.read(extension: id, key: "setting.\(setting.key)") {
                return SourceRepositoryParser.text(stored) ?? ""
            }
        } else if let stored = storedValues(id)[setting.key] {
            return stored
        }
        return setting.default?.text ?? ""
    }

    static func set(_ value: String, for setting: ExtensionManifest.Setting, extension id: String) {
        if isSecret(setting) {
            if value.isEmpty {
                ExtensionSecrets.delete(extension: id, key: "setting.\(setting.key)")
            } else {
                ExtensionSecrets.save(value, extension: id, key: "setting.\(setting.key)")
            }
            return
        }
        var values = storedValues(id)
        values[setting.key] = value
        if let data = try? JSONEncoder().encode(values) {
            try? FileManager.default.createDirectory(at: ExtensionFiles.directory(for: id), withIntermediateDirectories: true)
            try? data.write(to: ExtensionFiles.settings(for: id), options: .atomic)
        }
    }

    /// The manifest's defaults, for an extension that is not installed yet.
    static func defaults(of manifest: ExtensionManifest) -> [String: Any] {
        var result: [String: Any] = [:]
        for setting in manifest.settings where !setting.isButton {
            if let value = setting.default, value != .null { result[setting.key] = value.foundation }
        }
        return result
    }

    /// The object passed to the extension's `initialize`.
    static func configuration(for installed: InstalledExtension) -> [String: Any] {
        var result: [String: Any] = [:]
        for setting in installed.manifest.settings where !setting.isButton {
            let text = value(setting, extension: installed.id)
            if isToggle(setting) {
                result[setting.key] = ["true", "1", "yes", "on"].contains(text.lowercased())
            } else if setting.type?.lowercased() == "number", let number = Double(text) {
                result[setting.key] = number
            } else {
                result[setting.key] = text
            }
        }
        return result
    }

    /// Labels of required settings that are still empty.
    static func missing(for installed: InstalledExtension) -> [String] {
        installed.manifest.settings
            .filter { $0.required == true && !$0.isButton && value($0, extension: installed.id).isEmpty }
            .map { $0.label ?? $0.key }
    }

    /// Hosts of settings that grant network access (a custom server address).
    static func grantedHosts(for installed: InstalledExtension) -> [String] {
        installed.manifest.settings.filter { $0.grantsNetwork == true }
            .compactMap { URL(string: value($0, extension: installed.id))?.host }
    }

    /// Echo's own setting for the quality the extension is asked for; not shown to the extension.
    static let qualityKey = "__echo_quality"

    /// The download quality the user picked, else the extension's first (usually its best).
    static func quality(for installed: InstalledExtension) -> String? {
        let options = installed.manifest.qualityOptions.map(\.id)
        if let chosen = storedValues(installed.id)[qualityKey], options.contains(chosen) { return chosen }
        return options.first
    }

    static func setQuality(_ quality: String, for installed: InstalledExtension) {
        var values = storedValues(installed.id)
        values[qualityKey] = quality
        if let data = try? JSONEncoder().encode(values) {
            try? FileManager.default.createDirectory(at: ExtensionFiles.directory(for: installed.id), withIntermediateDirectories: true)
            try? data.write(to: ExtensionFiles.settings(for: installed.id), options: .atomic)
        }
    }

    /// Values of secret settings, kept out of the extension's log.
    static func secretValues(for installed: InstalledExtension) -> [String] {
        installed.manifest.settings.filter(isSecret).map { value($0, extension: installed.id) }.filter { $0.count >= 4 }
    }

    private static func storedValues(_ id: String) -> [String: String] {
        (try? Data(contentsOf: ExtensionFiles.settings(for: id)))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
}

// MARK: - Running installed extensions

/// Keeps one running context per installed extension and calls into it.
actor ExtensionHost {
    static let shared = ExtensionHost()

    /// Network settings for the extensions' sessions; nil for Echo's defaults.
    private let configuration: URLSessionConfiguration?

    init(configuration: URLSessionConfiguration? = nil) {
        self.configuration = configuration
    }

    private var runtimes: [String: ExtensionRuntime] = [:]
    private var logs: [String: [ExtensionRuntime.LogLine]] = [:]

    /// The extension's running context, started (and initialized with its settings) when needed.
    func runtime(for installed: InstalledExtension) throws -> ExtensionRuntime {
        if let runtime = runtimes[installed.id], !runtime.isStalled { return runtime }
        if let stalled = runtimes.removeValue(forKey: installed.id) { keepLog(of: stalled) }
        let runtime = try makeRuntime(for: installed)
        for line in logs[installed.id] ?? [] { runtime.record(line.level, line.message) }
        logs[installed.id] = nil
        runtimes[installed.id] = runtime
        return runtime
    }

    private func makeRuntime(for installed: InstalledExtension) throws -> ExtensionRuntime {
        guard let script = try? String(contentsOf: ExtensionFiles.script(for: installed.id), encoding: .utf8) else {
            throw ExtensionRuntime.RuntimeError.loadFailed(String(localized: "extensions_error_files_missing"))
        }
        let runtime = try ExtensionRuntime(
            id: installed.id, manifest: installed.manifest, script: script,
            allowsFiles: installed.compatibility.features.contains(.audio),
            extraHosts: ExtensionSettings.grantedHosts(for: installed), configuration: configuration)
        runtime.hideInLog(ExtensionSettings.secretValues(for: installed))
        return runtime
    }

    // MARK: Downloading side by side
    //
    // A context runs one call at a time (JavaScriptCore is single-threaded and the
    // extension's requests wait inside the call), so songs from one source used to
    // download one after another. Downloads now spread over a few contexts of the
    // same extension, each with its own settings and the same permissions.

    /// Contexts per extension that download at the same time, the main one included.
    static var downloadContexts: Int { min(3, FetchManager.parallelDownloads) }

    private var downloadWorkers: [String: [ExtensionRuntime]] = [:]
    private var leases: [ObjectIdentifier: Int] = [:]
    private var startingWorkers: [String: Int] = [:]

    /// The least busy context for a download, starting another one while all are busy.
    private func leaseDownloadRuntime(_ installed: InstalledExtension) async throws -> ExtensionRuntime {
        let main = try await started(installed)
        var workers = (downloadWorkers[installed.id] ?? []).filter { !$0.isStalled }
        downloadWorkers[installed.id] = workers
        var chosen = ([main] + workers).min { load($0) < load($1) } ?? main
        if load(chosen) > 0, workers.count + (startingWorkers[installed.id] ?? 0) + 1 < Self.downloadContexts {
            // Counted right away, so calls arriving meanwhile do not each start one.
            startingWorkers[installed.id, default: 0] += 1
            defer { startingWorkers[installed.id, default: 1] -= 1 }
            do {
                let worker = try makeRuntime(for: installed)
                worker.forwardLog(to: main)
                if worker.has("initialize") {
                    let answer = try await worker.call("initialize", [ExtensionSettings.configuration(for: installed)])
                    if let failure = ExtensionResults.failure(in: answer) { worker.record("warn", "initialize: \(failure)") }
                }
                workers = downloadWorkers[installed.id] ?? []
                // Not kept when the extension was stopped meanwhile (settings changed, updated).
                if runtimes[installed.id] === main, workers.count + 1 < Self.downloadContexts {
                    downloadWorkers[installed.id] = workers + [worker]
                    chosen = worker
                }
            } catch {
                // Downloads go on in the contexts that are running.
                main.record("warn", "Could not start another context for downloads: \(error.localizedDescription)")
            }
        }
        leases[ObjectIdentifier(chosen), default: 0] += 1
        return chosen
    }

    private func load(_ runtime: ExtensionRuntime) -> Int {
        leases[ObjectIdentifier(runtime)] ?? 0
    }

    private func release(_ runtime: ExtensionRuntime) {
        let key = ObjectIdentifier(runtime)
        let count = (leases[key] ?? 1) - 1
        leases[key] = count > 0 ? count : nil
    }

    private func started(_ installed: InstalledExtension) async throws -> ExtensionRuntime {
        let fresh = runtimes[installed.id] == nil || runtimes[installed.id]?.isStalled == true
        let runtime = try runtime(for: installed)
        if fresh, runtime.has("initialize") {
            let answer = try await runtime.call("initialize", [ExtensionSettings.configuration(for: installed)])
            if let failure = ExtensionResults.failure(in: answer) { runtime.record("warn", "initialize: \(failure)") }
        }
        return runtime
    }

    func call(_ installed: InstalledExtension, _ function: String, _ arguments: [Any] = []) async throws -> Any? {
        let runtime = try await started(installed)
        guard runtime.has(function) else { throw ExtensionRuntime.RuntimeError.missingFunction(function) }
        return try await runtime.call(function, arguments)
    }

    func exports(of installed: InstalledExtension) async throws -> [String] {
        try runtime(for: installed).exports
    }

    /// Stops the context, after settings changed or before an update or removal.
    func stop(_ id: String) async {
        for worker in downloadWorkers.removeValue(forKey: id) ?? [] where worker.has("cleanup") && !worker.isStalled {
            _ = try? await worker.call("cleanup", [], timeout: 5)
        }
        guard let runtime = runtimes.removeValue(forKey: id) else { return }
        if runtime.has("cleanup"), !runtime.isStalled { _ = try? await runtime.call("cleanup", [], timeout: 5) }
        keepLog(of: runtime)
    }

    func log(for id: String) -> [ExtensionRuntime.LogLine] {
        runtimes[id]?.log ?? logs[id] ?? []
    }

    private func keepLog(of runtime: ExtensionRuntime) {
        logs[runtime.id] = Array(runtime.log.suffix(100))
    }

    // MARK: Echo's questions

    func search(_ installed: InstalledExtension, query: String, sourceKey: String, limit: Int = 30) async throws -> [SourceTrack] {
        let runtime = try await started(installed)
        let answer: Any?
        if runtime.has("customSearch") {
            answer = try await runtime.call("customSearch", [query, ["limit": limit, "offset": 0]])
        } else {
            answer = try await runtime.call("searchTracks", [query, limit])
        }
        if let failure = ExtensionResults.failure(in: answer) { throw ExtensionRuntime.RuntimeError.script(failure) }
        return ExtensionResults.items(in: answer, sourceKey: sourceKey)
    }

    /// Only tracks, for matching a song.
    func searchTracks(_ installed: InstalledExtension, query: String, sourceKey: String) async throws -> [SourceTrack] {
        let runtime = try await started(installed)
        let answer: Any?
        if runtime.has("searchTracks") {
            answer = try await runtime.call("searchTracks", [query, 15])
        } else {
            answer = try await runtime.call("customSearch", [query, ["limit": 15, "offset": 0, "filter": "tracks"]])
        }
        return ExtensionResults.items(in: answer, sourceKey: sourceKey).filter { $0.kind == .track }
    }

    func track(_ installed: InstalledExtension, id: String, sourceKey: String) async throws -> SourceTrack? {
        ExtensionResults.item(try await call(installed, "getTrack", [id]), sourceKey: sourceKey, kind: .track)
    }

    /// An album (or playlist) with its tracks.
    func collection(_ item: SourceTrack, in installed: InstalledExtension) async throws -> ExtensionResults.Collection? {
        let function = item.kind == .playlist ? "getPlaylist" : "getAlbum"
        let answer = try await call(installed, function, [item.trackID])
        return ExtensionResults.collection(answer, sourceKey: item.sourceKey, kind: item.kind)
    }

    /// An artist with their albums.
    func artist(_ item: SourceTrack, in installed: InstalledExtension) async throws -> ExtensionResults.Collection? {
        let answer = try await call(installed, "getArtist", [item.trackID])
        return ExtensionResults.collection(answer, sourceKey: item.sourceKey, kind: .artist)
    }

    func lyrics(_ installed: InstalledExtension, title: String, artist: String, album: String?, duration: Double?,
                sourceKey: String) async throws -> SourceTrack? {
        let answer = try await call(installed, "fetchLyrics", [title, artist, album ?? "", Int((duration ?? 0).rounded())])
        guard let lyrics = ExtensionResults.lyrics(answer) else { return nil }
        return SourceTrack(sourceKey: sourceKey, trackID: "\(artist) - \(title)", title: title, artist: artist, album: album,
                           artworkURL: nil, audioURL: nil, format: nil, duration: duration,
                           lyrics: lyrics.plain, syncedLyrics: lyrics.synced, isrc: nil)
    }

    /// The track with its audio link, for extensions Echo may download through; nil for others.
    func resolveAudio(_ track: SourceTrack, in installed: InstalledExtension) async throws -> SourceTrack? {
        guard installed.compatibility.features.contains(.audio) else { return nil }
        let prepared = track.extensionPayload.flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        let audio = try await resolveDownload(track.trackID, in: installed, preparedContext: prepared)
        var resolved = track
        resolved.audioURL = audio.url
        resolved.format = audio.format
        resolved.audioHeaders = audio.headers
        return resolved
    }

    /// Asks the extension for a track's audio link and checks it. Called for
    /// every download attempt: links are often temporary or signed.
    /// Throws with the exact reason when Echo may not or cannot download.
    /// Resolves an extension-owned deferred preview link only when requested by the player.
    /// The returned URL must remain within the extension's declared network permissions.
    func resolvePreview(_ track: SourceTrack, in installed: InstalledExtension) async throws -> URL? {
        guard installed.manifest.requiredRuntimeFeatures.contains("deferredPreview@1") else { return nil }
        let runtime = try await started(installed)
        guard runtime.has("resolvePreview") else { return nil }
        let answer = try await runtime.call("resolvePreview", [["id": track.trackID]], timeout: 30)
        guard let object = answer as? [String: Any],
              let raw = SourceRepositoryParser.text(object["preview_url"]),
              let url = URL(string: raw),
              let host = url.host,
              ExtensionRuntime.isAllowed(url,
                  hosts: (installed.manifest.permissions?.network ?? []).compactMap(ExtensionRuntime.hostPattern),
                  allowHTTP: installed.manifest.permissions?.allowHttp == true)
        else { return nil }
        guard url.user == nil, url.password == nil else { return nil }
        return url
    }

    func resolveDownload(_ trackID: String, in installed: InstalledExtension,
                         preparedContext: [String: Any]? = nil) async throws -> ExtensionResolvedAudio {
        let support = ExtensionDownloadPolicy.current(installed.compatibility.download, for: installed)
        guard case .direct(let permission) = support else { throw ExtensionDownloadError.unavailable(support) }

        let runtime = try await leaseDownloadRuntime(installed)
        defer { release(runtime) }
        let quality = ExtensionSettings.quality(for: installed) ?? ""
        var prepared = preparedContext ?? [:]
        if prepared["raw_track"] == nil, let raw = preparedContext,
           raw["name"] != nil || raw["title"] != nil {
            prepared["raw_track"] = raw
        }
        if prepared["host_track"] == nil, let raw = preparedContext {
            prepared["host_track"] = [
                "id": trackID,
                "name": SourceRepositoryParser.text(raw["name"]) ?? SourceRepositoryParser.text(raw["title"]) ?? "",
                "artists": SourceRepositoryParser.text(raw["artists"]) ?? SourceRepositoryParser.text(raw["artist"]) ?? "",
                "album_name": SourceRepositoryParser.text(raw["album_name"]) ?? SourceRepositoryParser.text(raw["album"]) ?? ""
            ]
        }
        let options: [String: Any] = ["quality": quality, "preparedContext": prepared]
        var failure: ExtensionDownloadError?
        for function in ExtensionDownloadPolicy.resolvers where runtime.has(function) {
            do {
                let answer = try await runtime.call(function, [trackID, quality, options], timeout: 60)
                guard let audio = try ExtensionAudioAnswer.read(answer) else { continue }
                try ExtensionDownloadPolicy.check(audio.url, permission: permission, manifest: installed.manifest,
                                                  userServers: ExtensionDownloadPolicy.userServerHosts(for: installed))
                return audio
            } catch let error as ExtensionDownloadError {
                // A link that fails the checks is never tried through another function.
                if case .failed = error { failure = error; continue }
                throw error
            } catch let error as ExtensionRuntime.RuntimeError {
                failure = .failed(error.localizedDescription)
            }
        }
        // Extensions such as SoundCloud write the file themselves (from HLS segments, for example).
        if runtime.has("download") {
            return try await downloadFile(trackID, in: installed, runtime: runtime, quality: quality, options: options)
        }
        throw failure ?? .noLink
    }

    /// Lets the extension's `download(trackID, quality, outputPath, onProgress, options)` write
    /// the file in its own folder, then moves it out as a local file for Fetch to process.
    /// Every request it makes went through the runtime's host checks.
    private func downloadFile(_ trackID: String, in installed: InstalledExtension, runtime: ExtensionRuntime,
                              quality: String, options: [String: Any]) async throws -> ExtensionResolvedAudio {
        let folder = ExtensionFiles.files(for: installed.id).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("echo-\(UUID().uuidString).audio")
        let answer: Any?
        do {
            answer = try await runtime.call("download", [trackID, quality, output.path, NSNull(), options], timeout: 600)
        } catch let error as ExtensionRuntime.RuntimeError {
            throw ExtensionDownloadError.failed(error.localizedDescription)
        }
        if let failure = ExtensionAudioAnswer.failure(in: answer) { throw ExtensionDownloadError.failed(failure) }
        let object = answer as? [String: Any] ?? [:]
        // The extension may change the name (an extension that suits the format); it must stay in its folder.
        let written = ["file_path", "path", "output_path", "filePath"]
            .lazy.compactMap { SourceRepositoryParser.text(object[$0]) }.first.map { URL(fileURLWithPath: $0) } ?? output
        let file = written.standardizedFileURL
        guard file.path.hasPrefix(folder.path + "/"), FileManager.default.fileExists(atPath: file.path) else {
            throw ExtensionDownloadError.noLink
        }
        let moved = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-extension")
            .appendingPathExtension(file.pathExtension)
        try FileManager.default.moveItem(at: file, to: moved)

        var audio = ExtensionResolvedAudio(url: moved)
        let ext = file.pathExtension.lowercased()
        if FetchAudioSniffer.Format(fileExtension: ext) != nil { audio.format = ext }
        if let format = SourceRepositoryParser.text(object["format"]) ?? SourceRepositoryParser.text(object["actual_extension"]) {
            audio.format = ExtensionAudioAnswer.normalizedFormat(format) ?? audio.format
        }
        audio.codec = SourceRepositoryParser.text(object["audio_codec"])
        audio.bitDepth = ((object["bit_depth"] as? NSNumber)?.intValue).flatMap { $0 > 0 ? $0 : nil }
        audio.sampleRate = ((object["sample_rate"] as? NSNumber)?.intValue).flatMap { $0 > 0 ? $0 : nil }
        return audio
    }

    /// Runs a settings button (`testConnection`, `clearSession`…) and returns its message.
    func action(_ function: String, in installed: InstalledExtension) async throws -> String {
        let answer = try await call(installed, function, [])
        if let failure = ExtensionResults.failure(in: answer) { throw ExtensionRuntime.RuntimeError.script(failure) }
        if let object = answer as? [String: Any] {
            return SourceRepositoryParser.text(object["message"]) ?? String(localized: "extensions_action_done")
        }
        return SourceRepositoryParser.text(answer) ?? String(localized: "extensions_action_done")
    }
}

// MARK: - Reading answers

/// Turns what extensions return into Echo's types.
enum ExtensionResults {
    struct Collection: Sendable {
        var item: SourceTrack
        var tracks: [SourceTrack]
        /// An artist's albums.
        var albums: [SourceTrack]
    }

    /// The error of a `{success: false, error}` answer.
    static func failure(in answer: Any?) -> String? {
        guard let object = answer as? [String: Any], object["success"] as? Bool == false else { return nil }
        return SourceRepositoryParser.text(object["error"]) ?? SourceRepositoryParser.text(object["message"]) ?? "Failed"
    }

    /// A list of results: an array, or an object holding arrays (tracks, albums, artists…).
    static func items(in answer: Any?, sourceKey: String) -> [SourceTrack] {
        if let array = answer as? [Any] {
            return array.compactMap { item($0, sourceKey: sourceKey, kind: nil) }
        }
        guard let object = answer as? [String: Any] else { return [] }
        let groups: [(String, SourceItemKind?)] = [
            ("tracks", .track), ("songs", .track), ("items", nil), ("results", nil), ("data", nil),
            ("albums", .album), ("artists", .artist), ("playlists", .playlist),
        ]
        var result: [SourceTrack] = []
        for (key, kind) in groups {
            if let array = object[key] as? [Any] {
                result += array.compactMap { item($0, sourceKey: sourceKey, kind: kind) }
            } else if let nested = object[key] as? [String: Any], let array = nested["items"] as? [Any] {
                result += array.compactMap { item($0, sourceKey: sourceKey, kind: kind) }
            }
        }
        return result
    }

    static func item(_ value: Any?, sourceKey: String, kind fallback: SourceItemKind?) -> SourceTrack? {
        guard let object = value as? [String: Any] else { return nil }
        func text(_ keys: String...) -> String? {
            for key in keys { if let value = SourceRepositoryParser.text(object[key]) { return value } }
            return nil
        }
        guard let id = text("id", "spotify_id", "track_id"), let name = text("name", "title") else { return nil }
        let kind = text("item_type", "type").flatMap(itemKind(from:)) ?? fallback ?? .track
        var duration: Double?
        if let milliseconds = (object["duration_ms"] as? NSNumber)?.doubleValue, milliseconds > 0 {
            duration = milliseconds / 1000
        } else if let seconds = (object["duration"] as? NSNumber)?.doubleValue, seconds > 0 {
            duration = seconds
        }
        let artist = artists(object["artists"]) ?? artists(object["artist"]) ?? text("artist_name", "album_artist", "owner") ?? ""
        let extensionPayload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return SourceTrack(
            sourceKey: sourceKey,
            trackID: id,
            title: name,
            artist: kind == .artist ? "" : artist,
            album: kind == .track ? text("album_name", "album") : nil,
            artworkURL: image(object["cover_url"]) ?? image(object["images"]) ?? image(object["image_url"])
                ?? image(object["image"]) ?? image(object["thumbnail"]),
            audioURL: nil,
            format: nil,
            duration: duration,
            lyrics: nil,
            syncedLyrics: nil,
            isrc: text("isrc"),
            kind: kind,
            releaseDate: text("release_date", "year"),
            trackCount: (object["total_tracks"] as? NSNumber)?.intValue,
            extensionPayload: extensionPayload)
    }

    static func collection(_ answer: Any?, sourceKey: String, kind: SourceItemKind) -> Collection? {
        guard let object = answer as? [String: Any], var item = item(object, sourceKey: sourceKey, kind: kind) else { return nil }
        item.kind = kind
        var tracks = (object["tracks"] as? [Any] ?? []).compactMap { self.item($0, sourceKey: sourceKey, kind: .track) }
        for index in tracks.indices {
            if tracks[index].artworkURL == nil { tracks[index].artworkURL = item.artworkURL }
            if kind == .album, tracks[index].album == nil { tracks[index].album = item.title }
        }
        let albums = (object["albums"] as? [Any] ?? []).compactMap { self.item($0, sourceKey: sourceKey, kind: .album) }
        return Collection(item: item, tracks: tracks, albums: albums)
    }

    /// LRC text for synced lines, and plain text.
    static func lyrics(_ answer: Any?) -> (plain: String?, synced: String?)? {
        guard let object = answer as? [String: Any] else {
            return SourceRepositoryParser.text(answer).map { ($0, nil) }
        }
        if object["instrumental"] as? Bool == true { return nil }
        let lines = (object["lines"] as? [[String: Any]] ?? []).map { line -> (Double?, String) in
            let start = (line["startTimeMs"] as? NSNumber)?.doubleValue ?? (line["start_time_ms"] as? NSNumber)?.doubleValue
            let words = SourceRepositoryParser.text(line["words"]) ?? SourceRepositoryParser.text(line["text"]) ?? ""
            return (start, words)
        }
        let syncType = (object["syncType"] as? String ?? object["sync_type"] as? String ?? "").uppercased()
        var synced: String?
        if syncType != "UNSYNCED", !lines.isEmpty, lines.allSatisfy({ $0.0 != nil }) {
            synced = lines.map { "[\(timestamp($0.0 ?? 0))]\($0.1)" }.joined(separator: "\n")
        }
        let plain = SourceRepositoryParser.text(object["plainLyrics"]) ?? SourceRepositoryParser.text(object["plain_lyrics"])
            ?? (lines.isEmpty ? nil : lines.map(\.1).joined(separator: "\n"))
        guard synced != nil || plain != nil else { return nil }
        return (plain, synced)
    }

    static func timestamp(_ milliseconds: Double) -> String {
        let hundredths = Int((milliseconds / 10).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, (hundredths / 100) % 60, hundredths % 100)
    }

    private static func itemKind(from text: String) -> SourceItemKind? {
        switch text.lowercased() {
        case "track", "song", "audio": return .track
        case "album", "single", "ep", "compilation": return .album
        case "artist": return .artist
        case "playlist": return .playlist
        default: return nil
        }
    }

    private static func artists(_ value: Any?) -> String? {
        if let list = value as? [Any] {
            let names = list.compactMap { element -> String? in
                if let object = element as? [String: Any] { return SourceRepositoryParser.text(object["name"]) }
                return SourceRepositoryParser.text(element)
            }
            return names.isEmpty ? nil : names.joined(separator: ", ")
        }
        if let object = value as? [String: Any] { return SourceRepositoryParser.text(object["name"]) }
        return SourceRepositoryParser.text(value)
    }

    private static func image(_ value: Any?) -> URL? {
        switch value {
        case let text as String:
            guard SourceRepositoryParser.isWebURL(text) else { return nil }
            return URL(string: text)
        case let list as [Any]:
            // The largest image comes first in most answers.
            for element in list { if let url = image(element) { return url } }
            return nil
        case let object as [String: Any]:
            return image(object["url"]) ?? image(object["uri"])
        default:
            return nil
        }
    }
}
