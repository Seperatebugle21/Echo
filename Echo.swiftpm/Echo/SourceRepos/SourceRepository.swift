import Foundation

// MARK: - Repository format
//
// A repository is a JSON file at a URL the user adds in Fetch → Sources.
// It lists sources; each source says what it can do (search the catalog,
// find audio, covers or lyrics) and how: a URL template to call and JSON
// paths to read the answer. Echo runs no code from such a repository.
// The same URL field also takes extension registries (SourceRegistry.swift),
// whose JavaScript packages run sandboxed in ExtensionRuntime.
// Both formats are described in Documentation/SourceRepositories.md.

struct SourceRepositoryManifest: Codable, Hashable {
    /// Format version; Echo reads version 1.
    var echoSources: Int
    var name: String
    var author: String?
    var description: String?
    var homepage: URL?
    var sources: [SourceDefinition]
}

struct SourceDefinition: Codable, Hashable, Identifiable {
    enum Capability: String, Codable, CaseIterable, Hashable {
        /// Songs to browse and download in Fetch.
        case search
        /// Audio for songs Fetch downloads.
        case audio
        /// Covers for "Highest quality artwork".
        case artwork
        /// Lyrics, plain or synced (LRC).
        case lyrics
    }

    var id: String
    var name: String
    var capabilities: [Capability]
    var description: String?
    var icon: URL?
    var homepage: URL?
    /// Sent with every request of this source (an API key of your own, for example).
    var headers: [String: String]?
    var search: SourceEndpoint
    /// Optional second call, from a search result's `id` to its audio (or lyrics).
    var resolve: SourceEndpoint?
}

struct SourceEndpoint: Codable, Hashable {
    /// URL template. Placeholders: {query} {title} {artist} {album} {isrc}
    /// {duration} (seconds) and, in `resolve`, {id}. Values are URL-encoded.
    var url: String
    /// JSON path to the list of results; leave out when the answer itself is one result.
    var items: String?
    var fields: SourceFields
}

struct SourceFields: Codable, Hashable {
    var id: String?
    var title: String?
    var artist: String?
    var album: String?
    var artwork: String?
    /// JSON path to the audio URL, or to a value used in `audioURL`.
    var audio: String?
    /// Template that builds the audio URL from the fields: {id} {audio}.
    var audioURL: String?
    /// File format of the audio ("flac", "m4a", "mp3"…), or a JSON path to it.
    var format: String?
    var duration: String?
    /// "s" (default) or "ms".
    var durationUnit: String?
    var lyrics: String?
    var syncedLyrics: String?
    var isrc: String?
}

enum SourceItemKind: String, Codable, Hashable, Sendable {
    case track, album, artist, playlist
}

/// One result, read from a source's answer.
struct SourceTrack: Hashable, Identifiable, Sendable {
    var sourceKey: String
    var trackID: String
    var title: String
    var artist: String
    var album: String?
    var artworkURL: URL?
    var audioURL: URL?
    var format: String?
    var duration: Double?
    var lyrics: String?
    var syncedLyrics: String?
    var isrc: String?
    /// Extensions also return albums, artists and playlists.
    var kind: SourceItemKind = .track
    var releaseDate: String?
    var trackCount: Int?
    /// Headers the source needs for its audio link (authentication), kept in memory only.
    var audioHeaders: [String: String] = [:]
    /// The item as an installed extension returned it (JSON), passed back as its `preparedContext`.
    var extensionPayload: String?
    /// A short preview: a web link, or a `mornye-preview:` link the extension resolves.
    var previewLink: String?

    var id: String { "\(sourceKey)#\(kind.rawValue)#\(trackID)" }
}

/// A repository as added: where it came from and what it said.
struct SourceRepository: Codable, Hashable, Identifiable {
    var url: URL
    var manifest: SourceRepositoryManifest
    var updated: Date
    /// How the file was read; nil for repositories saved before registries existed.
    var format: SourceRegistryFormat?
    /// Installable extensions, for an extension registry.
    var extensions: [RegistryExtension]?

    var id: String { url.absoluteString }
    var registryFormat: SourceRegistryFormat { format ?? .echoSources }

    /// Identifies a source across repositories.
    static func key(repository: URL, source: String) -> String {
        "\(repository.absoluteString)#\(source)"
    }
}

/// A source with the repository it came from. For an installed extension,
/// `installed` is set and `source` describes what it can do.
struct SourceEntry: Identifiable, Hashable {
    var repository: SourceRepository
    var source: SourceDefinition
    var installed: InstalledExtension? = nil

    var id: String {
        installed.map { "extension:\($0.id)" } ?? SourceRepository.key(repository: repository.url, source: source.id)
    }
}

enum SourceRepositoryError: LocalizedError, Equatable {
    case invalidURL
    case unreachable
    case notARepository
    case unsupportedVersion(Int)
    case invalidSource(String)
    case notJSON
    case unknownFormat(String)
    case noExtensions

    var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "sources_error_invalid_url")
        case .unreachable: return String(localized: "sources_error_unreachable")
        case .notARepository: return String(localized: "sources_error_not_repository")
        case .unsupportedVersion: return String(localized: "sources_error_version")
        case .invalidSource(let name): return String(format: String(localized: "sources_error_invalid_source"), name)
        case .notJSON: return String(localized: "sources_error_not_json")
        case .unknownFormat(let found): return String(format: String(localized: "sources_error_unknown_format"), found)
        case .noExtensions: return String(localized: "sources_error_no_extensions")
        }
    }
}

// MARK: - Reading answers

enum SourceRepositoryParser {
    static let supportedVersion = 1
    static let maximumSize = 1_000_000

    static func manifest(from data: Data) throws -> SourceRepositoryManifest {
        guard data.count <= maximumSize,
              let manifest = try? JSONDecoder().decode(SourceRepositoryManifest.self, from: data)
        else { throw SourceRepositoryError.notARepository }
        guard manifest.echoSources == supportedVersion else {
            throw SourceRepositoryError.unsupportedVersion(manifest.echoSources)
        }
        var seen = Set<String>()
        for source in manifest.sources {
            guard !source.id.isEmpty, seen.insert(source.id).inserted, !source.capabilities.isEmpty,
                  isWebURL(source.search.url), source.resolve.map({ isWebURL($0.url) }) ?? true
            else { throw SourceRepositoryError.invalidSource(source.name) }
        }
        return manifest
    }

    /// http(s) only: http stays limited to the local network by App Transport Security.
    static func isWebURL(_ template: String) -> Bool {
        let lower = template.lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    /// Fills a URL template; every value is percent-encoded.
    static func render(_ template: String, _ values: [String: String]) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#/:")
        var result = template
        for (key, value) in values {
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            result = result.replacingOccurrences(of: "{\(key)}", with: encoded)
        }
        // Placeholders without a value become empty.
        result = result.replacingOccurrences(of: #"\{[a-z]+\}"#, with: "", options: .regularExpression)
        guard isWebURL(result) else { return nil }
        return URL(string: result)
    }

    /// Reads a value at a path such as `data.items[0].name`, `results`,
    /// `files[?format=Flac].name` (first element whose field matches) or `$` (the value itself).
    static func value(at path: String, in json: Any) -> Any? {
        var current: Any? = json
        for part in components(of: path) {
            switch part {
            case .key(let key):
                current = (current as? [String: Any])?[key]
            case .index(let index):
                guard let array = current as? [Any] else { return nil }
                let position = index < 0 ? array.count + index : index
                current = array.indices.contains(position) ? array[position] : nil
            case .match(let key, let wanted):
                current = (current as? [Any])?.first { element in
                    guard let field = (element as? [String: Any])?[key] else { return false }
                    return text(field)?.caseInsensitiveCompare(wanted) == .orderedSame
                }
            }
            if current == nil || current is NSNull { return nil }
        }
        return current
    }

    static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String:
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        case let array as [Any]:
            let parts = array.compactMap { text($0) }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        default:
            return nil
        }
    }

    /// The results in an answer.
    static func tracks(in data: Data, endpoint: SourceEndpoint, sourceKey: String, inherited: SourceTrack? = nil) -> [SourceTrack] {
        guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return [] }
        let items: [Any]
        if let path = endpoint.items {
            guard let found = value(at: path, in: json) else { return [] }
            items = (found as? [Any]) ?? [found]
        } else {
            items = (json as? [Any]) ?? [json]
        }
        return items.compactMap { track(from: $0, fields: endpoint.fields, sourceKey: sourceKey, inherited: inherited) }
    }

    private static func track(from item: Any, fields: SourceFields, sourceKey: String, inherited: SourceTrack?) -> SourceTrack? {
        func read(_ path: String?) -> String? { path.flatMap { text(value(at: $0, in: item)) } }

        guard let title = read(fields.title) ?? inherited?.title else { return nil }
        let trackID = read(fields.id) ?? inherited?.trackID ?? title
        var track = SourceTrack(
            sourceKey: sourceKey,
            trackID: trackID,
            title: title,
            artist: read(fields.artist) ?? inherited?.artist ?? "",
            album: read(fields.album) ?? inherited?.album,
            artworkURL: read(fields.artwork).flatMap(webURL) ?? inherited?.artworkURL,
            audioURL: nil,
            format: nil,
            duration: nil,
            lyrics: read(fields.lyrics) ?? inherited?.lyrics,
            syncedLyrics: read(fields.syncedLyrics) ?? inherited?.syncedLyrics,
            isrc: read(fields.isrc) ?? inherited?.isrc
        )

        let audio = read(fields.audio)
        if let template = fields.audioURL {
            if audio != nil || fields.audio == nil {
                track.audioURL = render(template, ["id": trackID, "audio": audio ?? ""])
            }
        } else {
            track.audioURL = audio.flatMap(webURL)
        }
        if track.audioURL == nil { track.audioURL = inherited?.audioURL }

        if let format = fields.format {
            track.format = (read(format) ?? format).lowercased()
        } else if let ext = track.audioURL?.pathExtension, !ext.isEmpty {
            track.format = ext.lowercased()
        }
        if track.format == nil { track.format = inherited?.format }

        if let raw = read(fields.duration), let number = Double(raw) {
            track.duration = fields.durationUnit == "ms" ? number / 1000 : number
        } else {
            track.duration = inherited?.duration
        }
        return track
    }

    private static func webURL(_ string: String) -> URL? {
        isWebURL(string) ? URL(string: string) : nil
    }

    private enum PathComponent { case key(String), index(Int), match(String, String) }

    private static func components(of path: String) -> [PathComponent] {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard trimmed != "$", !trimmed.isEmpty else { return [] }
        var result: [PathComponent] = []
        var body = trimmed.hasPrefix("$.") ? String(trimmed.dropFirst(2)) : trimmed
        while !body.isEmpty {
            if body.hasPrefix("[") {
                guard let close = body.firstIndex(of: "]") else { break }
                let inside = String(body[body.index(after: body.startIndex)..<close])
                if inside.hasPrefix("?"), let equals = inside.firstIndex(of: "=") {
                    result.append(.match(String(inside[inside.index(after: inside.startIndex)..<equals]),
                                         String(inside[inside.index(after: equals)...])))
                } else if let index = Int(inside) {
                    result.append(.index(index))
                } else {
                    result.append(.key(inside.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))))
                }
                body = String(body[body.index(after: close)...])
                if body.hasPrefix(".") { body.removeFirst() }
            } else {
                let end = body.firstIndex { $0 == "." || $0 == "[" } ?? body.endIndex
                result.append(.key(String(body[..<end])))
                body = String(body[end...])
                if body.hasPrefix(".") { body.removeFirst() }
            }
        }
        return result
    }
}
