import Foundation

// MARK: - Registries
//
// A URL added in Fetch → Sources can point at different kinds of files.
// Each adapter recognizes one format and turns it into a SourceRepository:
// Echo's own declarative sources, or a list of installable extensions
// (Mornye / SpotiFLAC style). New formats are a new adapter in `adapters`.

enum SourceRegistryFormat: String, Codable, Hashable, Sendable {
    /// Echo's JSON source repository (Documentation/SourceRepositories.md).
    case echoSources
    /// A registry of extension packages (`.sflx`), as used by Mornye and SpotiFLAC.
    case extensionRegistry

    var title: String {
        switch self {
        case .echoSources: return "Echo"
        case .extensionRegistry: return "Mornye / SpotiFLAC"
        }
    }
}

/// One extension as a registry lists it.
struct RegistryExtension: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var version: String
    var summary: String?
    var author: String?
    var downloadURL: URL
    /// Lowercase hex SHA-256 of the package, when the registry gives one.
    var sha256: String?
    var iconURL: URL?
    var category: String?
    var tags: [String]
    var minAppVersion: String?
    var updated: String?

    /// Connects to a server the user runs.
    var isSelfHosted: Bool {
        tags.contains { $0.caseInsensitiveCompare("self-hosted") == .orderedSame }
    }

    /// The registry tag stating that downloading is permitted, if it has one
    /// (see `ExtensionDownloadPolicy.permittingTags`).
    var downloadPermissionTag: String? {
        tags.first { tag in ExtensionDownloadPolicy.permittingTags.contains(tag.lowercased()) }
    }
}

protocol SourceRegistryAdapter {
    static var format: SourceRegistryFormat { get }
    static func recognizes(_ json: Any) -> Bool
    static func repository(from data: Data, json: Any, url: URL) throws -> SourceRepository
}

enum SourceRegistryReader {
    static let adapters: [SourceRegistryAdapter.Type] = [EchoSourcesAdapter.self, ExtensionRegistryAdapter.self]
    static let maximumSize = 2_000_000

    /// Reads whatever the URL served, with the first adapter that recognizes it.
    static func repository(from data: Data, url: URL) throws -> SourceRepository {
        guard data.count <= maximumSize else { throw SourceRepositoryError.notARepository }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw SourceRepositoryError.notJSON }
        for adapter in adapters where adapter.recognizes(json) {
            return try adapter.repository(from: data, json: json, url: url)
        }
        throw SourceRepositoryError.unknownFormat(describe(json))
    }

    /// A short description of an unknown file, for the error message.
    static func describe(_ json: Any) -> String {
        if let object = json as? [String: Any] {
            return object.keys.sorted().prefix(8).joined(separator: ", ")
        }
        if let array = json as? [Any] {
            return "[\(array.count)]"
        }
        return String(describing: type(of: json))
    }
}

// MARK: - Echo sources

enum EchoSourcesAdapter: SourceRegistryAdapter {
    static let format = SourceRegistryFormat.echoSources

    static func recognizes(_ json: Any) -> Bool {
        (json as? [String: Any])?["echoSources"] != nil
    }

    static func repository(from data: Data, json: Any, url: URL) throws -> SourceRepository {
        SourceRepository(url: url, manifest: try SourceRepositoryParser.manifest(from: data), updated: Date(),
                         format: .echoSources, extensions: nil)
    }
}

// MARK: - Extension registries (Mornye, SpotiFLAC)

/// `{"version": 1, "extensions": [{"id", "display_name", "version",
/// "download_url", "sha256", …}]}` or a bare array of those entries. Field
/// names in snake_case and camelCase are both read.
enum ExtensionRegistryAdapter: SourceRegistryAdapter {
    static let format = SourceRegistryFormat.extensionRegistry

    static func recognizes(_ json: Any) -> Bool {
        guard let list = entries(in: json), !list.isEmpty else { return false }
        return list.contains { downloadValue(in: $0) != nil }
    }

    static func repository(from data: Data, json: Any, url: URL) throws -> SourceRepository {
        guard let list = entries(in: json) else { throw SourceRepositoryError.unknownFormat(SourceRegistryReader.describe(json)) }
        var seen = Set<String>()
        let extensions = list.compactMap { extensionEntry(from: $0, registryURL: url) }.filter { seen.insert($0.id).inserted }
        guard !extensions.isEmpty else { throw SourceRepositoryError.noExtensions }

        let object = json as? [String: Any]
        let name = string(object?["name"]) ?? string(object?["title"]) ?? defaultName(for: url)
        let manifest = SourceRepositoryManifest(
            echoSources: SourceRepositoryParser.supportedVersion,
            name: name,
            author: string(object?["author"]) ?? string(object?["maintainer"]),
            description: string(object?["description"]),
            homepage: string(object?["homepage"]).flatMap(URL.init(string:)),
            sources: [])
        return SourceRepository(url: url, manifest: manifest, updated: Date(), format: .extensionRegistry, extensions: extensions)
    }

    static func entries(in json: Any) -> [[String: Any]]? {
        if let array = json as? [[String: Any]] { return array }
        guard let object = json as? [String: Any] else { return nil }
        for key in ["extensions", "packages", "plugins", "items"] {
            if let array = object[key] as? [[String: Any]] { return array }
        }
        return nil
    }

    static func extensionEntry(from item: [String: Any], registryURL: URL) -> RegistryExtension? {
        guard let id = string(item["id"]) ?? string(item["name"]),
              let link = downloadValue(in: item),
              let downloadURL = URL(string: link, relativeTo: registryURL)?.absoluteURL,
              ["https", "http"].contains(downloadURL.scheme?.lowercased() ?? "")
        else { return nil }
        let checksum = (string(item["sha256"]) ?? string(item["checksum"]) ?? string(item["hash"]))
            .map { $0.lowercased().replacingOccurrences(of: "sha256:", with: "") }
            .flatMap { $0.count == 64 && $0.allSatisfy(\.isHexDigit) ? $0 : nil }
        return RegistryExtension(
            id: id,
            name: string(item["display_name"]) ?? string(item["displayName"]) ?? string(item["name"]) ?? id,
            version: string(item["version"]) ?? "0",
            summary: string(item["description"]),
            author: string(item["author"]),
            downloadURL: downloadURL,
            sha256: checksum,
            iconURL: (string(item["icon_url"]) ?? string(item["iconUrl"])).flatMap { URL(string: $0, relativeTo: registryURL)?.absoluteURL },
            category: string(item["category"]),
            tags: (item["tags"] as? [Any])?.compactMap(string) ?? [],
            minAppVersion: string(item["min_app_version"]) ?? string(item["minAppVersion"]),
            updated: string(item["updated_at"]) ?? string(item["updatedAt"]))
    }

    private static func downloadValue(in item: [String: Any]) -> String? {
        string(item["download_url"]) ?? string(item["downloadUrl"]) ?? string(item["downloadURL"]) ?? string(item["url"])
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }

    /// "owner/repo" for a raw GitHub file, else the host.
    static func defaultName(for url: URL) -> String {
        let parts = url.pathComponents.filter { $0 != "/" }
        if url.host?.contains("githubusercontent.com") == true, parts.count >= 2 {
            return "\(parts[0])/\(parts[1])"
        }
        return url.host ?? url.absoluteString
    }
}

// MARK: - Versions

enum ExtensionVersion {
    /// Compares dotted versions numerically ("1.10.2" > "1.9"); other text compares as text.
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        let a = parts(candidate), b = parts(installed)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "+" })
            .map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }
}
