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
        guard let script = try? String(contentsOf: ExtensionFiles.script(for: installed.id), encoding: .utf8) else {
            throw ExtensionRuntime.RuntimeError.loadFailed(String(localized: "extensions_error_files_missing"))
        }
        let runtime = try ExtensionRuntime(
            id: installed.id, manifest: installed.manifest, script: script,
            allowsFiles: installed.compatibility.features.contains(.audio),
            extraHosts: ExtensionSettings.grantedHosts(for: installed), configuration: configuration)
        runtime.hideInLog(ExtensionSettings.secretValues(for: installed))
        for line in logs[installed.id] ?? [] { runtime.record(line.level, line.message) }
        logs[installed.id] = nil
        runtimes[installed.id] = runtime
        return runtime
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
        let audio = try await resolveDownload(track.trackID, in: installed, prepared: track.extensionPayload)
        var resolved = track
        resolved.audioURL = audio.url
        resolved.format = audio.format
        resolved.audioHeaders = audio.headers
        return resolved
    }

    /// Asks the extension for a track's audio link and checks it. Called for
    /// every download attempt: links are often temporary or signed.
    /// Throws with the exact reason when Echo may not or cannot download.
    func resolveDownload(_ trackID: String, in installed: InstalledExtension,
                         prepared payload: String? = nil) async throws -> ExtensionResolvedAudio {
        let support = ExtensionDownloadPolicy.current(installed.compatibility.download, for: installed)
        guard case .direct(let permission) = support else { throw ExtensionDownloadError.unavailable(support) }

        let runtime = try await started(installed)
        let quality = ExtensionSettings.quality(for: installed) ?? ""
        let options: [String: Any] = [
            "quality": quality,
            "preparedContext": ExtensionResults.preparedContext(trackID: trackID, payload: payload),
        ]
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
        throw failure ?? .noLink
    }

    /// A link to a short preview of the track: its own web link, or a
    /// `mornye-preview:` link resolved by the extension (`deferredPreview`).
    func resolvePreview(_ track: SourceTrack, in installed: InstalledExtension) async throws -> URL? {
        guard let link = track.previewLink, !link.isEmpty else { return nil }
        let extra = ExtensionSettings.grantedHosts(for: installed)
        if link.lowercased().hasPrefix("mornye-preview:") {
            let runtime = try await started(installed)
            guard runtime.has("resolvePreview") else { return nil }
            var input = ExtensionResults.preparedContext(trackID: track.trackID, payload: track.extensionPayload)["track"]
                as? [String: Any] ?? [:]
            input["id"] = track.trackID
            input["preview_url"] = link
            let answer = try await runtime.call("resolvePreview", [input], timeout: 30)
            if let failure = ExtensionResults.failure(in: answer) { throw ExtensionRuntime.RuntimeError.script(failure) }
            return ExtensionResults.previewURL(in: answer, manifest: installed.manifest, extraHosts: extra)
        }
        return ExtensionResults.previewURL(in: link, manifest: installed.manifest, extraHosts: extra)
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
            extensionPayload: kind == .track ? payload(object) : nil,
            previewLink: text("preview_url", "previewUrl"))
    }

    /// The item as JSON, for the extension's `preparedContext` (left out when large).
    static func payload(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object), data.count <= 64_000 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The `preparedContext` for a download or preview: the track as the extension returned it.
    static func preparedContext(trackID: String, payload: String?) -> [String: Any] {
        var context: [String: Any] = ["track_id": trackID]
        guard let data = payload?.data(using: .utf8),
              let track = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return context }
        // `raw_track` is left out on purpose: it means the service's own answer, which Echo does not keep.
        context["track"] = track
        context["host_track"] = track
        context["formatted_track"] = track
        return context
    }

    /// The link in a `resolvePreview` answer, if Echo may play it.
    static func previewURL(in answer: Any?, manifest: ExtensionManifest, extraHosts: [String] = []) -> URL? {
        let text = (answer as? [String: Any]).flatMap { SourceRepositoryParser.text($0["preview_url"] ?? $0["url"]) }
            ?? SourceRepositoryParser.text(answer)
        guard let text, let url = URL(string: text), let host = url.host,
              !ExtensionDownloadPolicy.isThirdPartyService(host) else { return nil }
        let hosts = ((manifest.permissions?.network ?? []) + extraHosts).compactMap(ExtensionRuntime.hostPattern)
        return ExtensionRuntime.isAllowed(url, hosts: hosts, allowHTTP: manifest.permissions?.allowHttp == true) ? url : nil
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
