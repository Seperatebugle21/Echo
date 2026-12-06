import CryptoKit
import Foundation

// MARK: - Manifest (manifest.json inside a .sflx package)

/// A JSON value of a setting's default.
enum ExtensionJSONValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else { self = .null }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var text: String {
        switch self {
        case .string(let value): return value
        case .number(let value): return value == value.rounded() ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        case .null: return ""
        }
    }

    var foundation: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        }
    }
}

struct ExtensionManifest: Codable, Hashable, Sendable {
    struct Permissions: Codable, Hashable, Sendable {
        var network: [String]?
        var storage: Bool?
        var file: Bool?
        var allowHttp: Bool?
    }

    struct Setting: Codable, Hashable, Sendable, Identifiable {
        var key: String
        var label: String?
        var type: String?
        var required: Bool?
        var secret: Bool?
        var description: String?
        var action: String?
        var options: [String]?
        var `default`: ExtensionJSONValue?
        /// The value is a server address the extension may then reach.
        var grantsNetwork: Bool?

        var id: String { key }
        var isButton: Bool { type == "button" }
    }

    struct QualityOption: Codable, Hashable, Sendable {
        var id: String
        var label: String?
    }

    var name: String
    var displayName: String?
    var version: String?
    var description: String?
    var author: String?
    var types: [String]
    var permissions: Permissions?
    var settings: [Setting]
    var qualityOptions: [QualityOption]
    var requiredRuntimeFeatures: [String]
    var icon: String?
    var minAppVersion: String?
    var main: String?
    /// The author states that downloading through this extension is permitted
    /// (its own files, Creative Commons or free downloads, a library the user owns).
    var downloadPermitted: Bool?

    enum CodingKeys: String, CodingKey {
        case name, displayName, version, description, author, type, permissions, settings
        case qualityOptions, requiredRuntimeFeatures, icon, minAppVersion, main, downloadPermitted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        author = try? c.decodeIfPresent(String.self, forKey: .author)
        if let list = try? c.decode([String].self, forKey: .type) {
            types = list
        } else if let single = try? c.decode(String.self, forKey: .type) {
            types = [single]
        } else {
            types = []
        }
        permissions = try? c.decodeIfPresent(Permissions.self, forKey: .permissions)
        // A setting this version does not understand is left out instead of failing the whole manifest.
        settings = ((try? c.decodeIfPresent([FailableSetting].self, forKey: .settings)) ?? []).compactMap(\.value)
        qualityOptions = (try? c.decodeIfPresent([QualityOption].self, forKey: .qualityOptions)) ?? []
        requiredRuntimeFeatures = (try? c.decodeIfPresent([String].self, forKey: .requiredRuntimeFeatures)) ?? []
        icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        minAppVersion = try? c.decodeIfPresent(String.self, forKey: .minAppVersion)
        main = try? c.decodeIfPresent(String.self, forKey: .main)
        downloadPermitted = try? c.decodeIfPresent(Bool.self, forKey: .downloadPermitted)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encode(types, forKey: .type)
        try c.encodeIfPresent(permissions, forKey: .permissions)
        try c.encode(settings, forKey: .settings)
        try c.encode(qualityOptions, forKey: .qualityOptions)
        try c.encode(requiredRuntimeFeatures, forKey: .requiredRuntimeFeatures)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(minAppVersion, forKey: .minAppVersion)
        try c.encodeIfPresent(main, forKey: .main)
        try c.encodeIfPresent(downloadPermitted, forKey: .downloadPermitted)
    }

    private struct FailableSetting: Decodable {
        let value: Setting?
        init(from decoder: Decoder) throws { value = try? Setting(from: decoder) }
    }
}

// MARK: - Package

/// A downloaded extension: its manifest, script and icon.
struct ExtensionPackage: Sendable {
    var manifest: ExtensionManifest
    var script: String
    var icon: Data?
    /// The archive as downloaded, kept to install it.
    var archive: Data

    enum PackageError: LocalizedError, Equatable {
        case checksumMismatch
        case missingManifest
        case invalidManifest
        case missingScript(String)

        var errorDescription: String? {
            switch self {
            case .checksumMismatch: return String(localized: "extensions_error_checksum")
            case .missingManifest: return String(localized: "extensions_error_no_manifest")
            case .invalidManifest: return String(localized: "extensions_error_bad_manifest")
            case .missingScript(let name): return String(format: String(localized: "extensions_error_no_script"), name)
            }
        }
    }

    /// Reads an archive, after checking it against the registry's checksum.
    init(archive: Data, expectedSHA256: String?) throws {
        if let expected = expectedSHA256, Self.sha256(archive) != expected.lowercased() {
            throw PackageError.checksumMismatch
        }
        let files = try ZipArchive.files(in: archive)
        // Packages put their files at the root; some wrap them in one folder.
        let prefix = files.keys.first { $0.hasSuffix("manifest.json") && $0.split(separator: "/").count <= 2 }
            .map { String($0.dropLast("manifest.json".count)) }
        guard let prefix, let manifestData = files[prefix + "manifest.json"] else { throw PackageError.missingManifest }
        guard let manifest = try? JSONDecoder().decode(ExtensionManifest.self, from: manifestData) else {
            throw PackageError.invalidManifest
        }
        let scriptName = manifest.main ?? "index.js"
        guard let scriptData = files[prefix + scriptName], let script = String(data: scriptData, encoding: .utf8) else {
            throw PackageError.missingScript(scriptName)
        }
        self.manifest = manifest
        self.script = script
        self.icon = manifest.icon.flatMap { files[prefix + $0] }
        self.archive = archive
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Compatibility

/// What an extension can do in Echo, and why not when it cannot.
struct ExtensionCompatibility: Codable, Hashable, Sendable {
    enum Status: String, Codable, Sendable { case compatible, partial, incompatible }

    enum Feature: String, Codable, CaseIterable, Hashable, Sendable {
        case search, track, album, artist, artwork, lyrics, audio
    }

    /// The outcome of a real search made while checking an extension that asks for
    /// runtime features Echo lacks: only a search that answers shows those features are not needed for it.
    enum Probe: Hashable, Sendable {
        case worked(Int)
        case empty
        case failed(String)
    }

    enum Note: Codable, Hashable, Sendable {
        /// Asks for host features Echo does not have (signed sessions, segment downloads…);
        /// whatever needs them, downloading in particular, does not work.
        case missingRuntimeFeatures([String])
        /// The check's test search answered with results.
        case searchWorked(Int)
        /// The check's test search answered, without results.
        case searchEmpty
        /// The check's test search failed (usually because it needs a missing feature).
        case searchFailed(String)
        /// No longer given (rules revision 2 and earlier); `download` says why now.
        case downloadNotAllowed
        /// No longer given (rules revision 2 and earlier); see `ExtensionDownloadSupport.fileOnly`.
        case downloadWithoutURL
        /// The script failed to load.
        case scriptFailed(String)
        /// Did not register any function Echo uses.
        case nothingUsable
        /// Settings that must be filled in first.
        case needsSettings([String])
    }

    var status: Status
    var features: [Feature]
    var notes: [Note]
    /// Whether, and why (not), Echo downloads through the extension; nil in checks from before revision 3.
    var download: ExtensionDownloadSupport? = nil

    /// Downloading, judged separately from everything else: an extension is
    /// never marked incompatible only because it cannot download.
    var downloadSupport: ExtensionDownloadSupport { download ?? .unavailable }

    var capabilities: [SourceDefinition.Capability] {
        var result: [SourceDefinition.Capability] = []
        if features.contains(.search) { result.append(.search) }
        if features.contains(.audio) { result.append(.audio) }
        if features.contains(.artwork) { result.append(.artwork) }
        if features.contains(.lyrics) { result.append(.lyrics) }
        return result
    }

    /// Host features Echo provides. Others are not imitated; an extension asking
    /// for them is only used for what works without them, as a test search shows.
    /// Exact feature versions implemented by Echo. A base feature name alone
    /// is never enough to claim compatibility with every future version.
    static let supportedRuntimeFeatureVersions: [String: Int] = [
        "downloadSegments": 1,
        "preparedContext": 1,
        "deferredPreview": 1
    ]

    /// Increased when the rules change, so stored checks are redone.
    static let rulesRevision = 9

    static func missingFeatures(of manifest: ExtensionManifest) -> [String] {
        manifest.requiredRuntimeFeatures.filter { feature in
            let parts = feature.split(separator: "@", maxSplits: 1).map(String.init)
            guard parts.count == 2, let requiredVersion = Int(parts[1]),
                  let supportedVersion = supportedRuntimeFeatureVersions[parts[0]] else { return true }
            return requiredVersion > supportedVersion
        }
    }

    /// Judges a package from its manifest and the functions its script registers
    /// (`exports` nil when the script was not run yet: the script text is searched instead).
    static func assess(manifest: ExtensionManifest, listing: RegistryExtension?, script: String,
                       exports: [String]?, loadError: String? = nil, probe: Probe? = nil) -> ExtensionCompatibility {
        if let loadError {
            return ExtensionCompatibility(status: .incompatible, features: [], notes: [.scriptFailed(loadError)])
        }
        let missing = missingFeatures(of: manifest)

        let has: (String) -> Bool = { name in
            if let exports { return exports.contains(name) }
            return script.range(of: #"\b"# + name + #"\s*[:,(]"#, options: .regularExpression) != nil
        }
        let types = Set(manifest.types)
        var features: [Feature] = []
        var notes: [Note] = missing.isEmpty ? [] : [.missingRuntimeFeatures(missing)]

        if has("customSearch") || has("searchTracks") { features += [.search, .artwork] }
        if has("getTrack") { features.append(.track) }
        if has("getAlbum") { features.append(.album) }
        if has("getArtist") { features.append(.artist) }
        if has("fetchLyrics") && (types.contains("lyrics_provider") || types.isEmpty) { features.append(.lyrics) }

        // Downloading is judged on its own: what the extension can do and whether it is permitted.
        let download = ExtensionDownloadPolicy.classify(manifest: manifest, listing: listing, missing: missing, has: has)
        if download.allowsDownloading { features.append(.audio) }

        switch probe {
        case .worked(let count): notes.append(.searchWorked(count))
        case .empty: notes.append(.searchEmpty)
        case .failed(let message):
            return ExtensionCompatibility(status: .incompatible, features: [], notes: notes + [.searchFailed(message)],
                                          download: download)
        case nil: break
        }

        let required = manifest.settings.filter { $0.required == true && !$0.isButton }.map { $0.label ?? $0.key }
        if !required.isEmpty { notes.append(.needsSettings(required)) }

        guard !features.isEmpty else {
            return ExtensionCompatibility(status: .incompatible, features: [], notes: notes + [.nothingUsable],
                                          download: download)
        }
        var limited = notes.contains {
            switch $0 {
            case .needsSettings, .searchWorked: return false
            default: return true
            }
        }
        switch download {
        case .notPermitted, .needsRuntimeFeatures, .fileOnly: limited = true
        default: break
        }
        return ExtensionCompatibility(status: limited ? .partial : .compatible, features: features, notes: notes,
                                      download: download)
    }
}

extension ExtensionCompatibility {
    /// The same check with downloading judged again under the current rules, from the
    /// installed manifest and script, so a rules change reaches installed extensions too.
    func redoingDownload(manifest: ExtensionManifest, listing: RegistryExtension?, script: String) -> ExtensionCompatibility {
        // A script that failed, or a test search that failed, decides on its own.
        let decisive = notes.contains {
            switch $0 {
            case .scriptFailed, .searchFailed: return true
            default: return false
            }
        }
        guard !decisive else { return self }
        let has: (String) -> Bool = { name in
            script.range(of: #"\b"# + name + #"\s*[:,(]"#, options: .regularExpression) != nil
        }
        var result = self
        let download = ExtensionDownloadPolicy.classify(manifest: manifest, listing: listing,
                                                        missing: Self.missingFeatures(of: manifest), has: has)
        result.download = download
        result.features.removeAll { $0 == .audio }
        if download.allowsDownloading { result.features.append(.audio) }
        result.notes.removeAll { $0 == .nothingUsable }
        if result.features.isEmpty {
            result.status = .incompatible
            result.notes.append(.nothingUsable)
        } else {
            let limited = result.notes.contains {
                switch $0 {
                case .needsSettings, .searchWorked: return false
                default: return true
                }
            }
            switch download {
            case .notPermitted, .needsRuntimeFeatures, .fileOnly: result.status = .partial
            default: result.status = limited ? .partial : .compatible
            }
        }
        return result
    }
}

extension ExtensionCompatibility.Note {
    var message: String {
        switch self {
        case .missingRuntimeFeatures(let features):
            return String(format: String(localized: "extensions_note_runtime"), features.joined(separator: ", "))
        case .downloadNotAllowed:
            return String(localized: "extensions_note_download_not_allowed")
        case .downloadWithoutURL:
            return String(localized: "extensions_note_download_without_url")
        case .scriptFailed(let message):
            return String(format: String(localized: "extensions_note_script_failed"), message)
        case .nothingUsable:
            return String(localized: "extensions_note_nothing_usable")
        case .searchWorked(let count):
            return String(format: String(localized: "extensions_note_search_worked"), count)
        case .searchEmpty:
            return String(localized: "extensions_note_search_empty")
        case .searchFailed(let message):
            return String(format: String(localized: "extensions_note_search_failed"), message)
        case .needsSettings(let labels):
            return String(format: String(localized: "extensions_note_needs_settings"), labels.joined(separator: ", "))
        }
    }
}

// MARK: - Installed

/// An installed extension; its files live in `ExtensionFiles.directory(for:)`.
struct InstalledExtension: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var registryURL: URL?
    var registryName: String
    var listing: RegistryExtension
    var manifest: ExtensionManifest
    var installed: Date
    var compatibility: ExtensionCompatibility

    var name: String { manifest.displayName ?? listing.name }
    var version: String { manifest.version ?? listing.version }

    /// How Echo lists it among the sources.
    var definition: SourceDefinition {
        SourceDefinition(
            id: id,
            name: name,
            capabilities: compatibility.capabilities,
            description: listing.summary ?? manifest.description,
            icon: listing.iconURL,
            homepage: nil,
            headers: nil,
            search: SourceEndpoint(url: "extension://\(id)", items: nil, fields: SourceFields()),
            resolve: nil)
    }
}

/// Where installed extensions keep their files.
enum ExtensionFiles {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SourceRepositories/Extensions", isDirectory: true)
    }

    static func directory(for id: String) -> URL {
        let safe = id.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "-" }
        return root.appendingPathComponent(String(safe), isDirectory: true)
    }

    static func script(for id: String) -> URL { directory(for: id).appendingPathComponent("index.js") }
    static func icon(for id: String) -> URL { directory(for: id).appendingPathComponent("icon") }
    static func storage(for id: String) -> URL { directory(for: id).appendingPathComponent("storage.json") }
    static func settings(for id: String) -> URL { directory(for: id).appendingPathComponent("settings.json") }
    static func files(for id: String) -> URL { directory(for: id).appendingPathComponent("files", isDirectory: true) }
}
