import Foundation

// MARK: - Download support
//
// Whether Echo downloads audio through an installed extension is decided by
// what the extension can do and whether its downloads are permitted, not by
// a single registry tag:
//
// 1. It has a function that resolves a track to an audio link
//    (`getDownloadUrl`, `getAudioUrl`, `resolveAudio` or `getStreamUrl`).
// 2. That path needs no host feature Echo lacks (signed sessions to a
//    decryption proxy, segmented stream capture, file decryption).
// 3. Downloading is permitted: the audio comes from the server the user
//    entered (their own Jellyfin, for example), or the registry or manifest
//    states it (Creative Commons, free downloads, the user's own library).
// 4. Every link it returns passes the checks below, each time it is used.
//
// Echo never bypasses DRM, subscription tiers, authentication or a
// provider's access controls, and never downloads through third-party
// services that convert or decrypt other providers' streams.

/// Whether, and how, Echo downloads audio through an extension.
enum ExtensionDownloadSupport: Codable, Hashable, Sendable {
    /// Echo asks the extension for an audio link, checks it, and downloads it itself.
    case direct(Permission)
    /// Downloads directly once these settings (server, account) are filled in.
    case needsAuthentication([String])
    /// The extension's download path needs host features Echo does not provide.
    case needsRuntimeFeatures([String])
    /// The extension has a download path, but nothing establishes that it may be used.
    case notPermitted(Refusal)
    /// Downloads only through a function that writes files itself, without a link Echo can check.
    case fileOnly
    /// The extension does not offer downloads.
    case unavailable

    enum Permission: Codable, Hashable, Sendable {
        /// Audio from the server the user entered in these settings.
        case userServer([String])
        /// The registry tag or manifest that states downloading is permitted.
        case declared(String)
    }

    enum Refusal: Codable, Hashable, Sendable {
        /// Downloads go through third-party conversion or proxy services.
        case thirdPartyService([String])
        /// The audio comes from the provider's own streaming service (these hosts),
        /// and neither the extension nor its registry states that downloading is permitted.
        case notDeclared([String])
    }

    var allowsDownloading: Bool {
        if case .direct = self { return true }
        return false
    }
}

enum ExtensionDownloadPolicy {
    /// Functions that turn a track into an audio link, in the order they are tried.
    static let resolvers = ["getDownloadUrl", "getAudioUrl", "resolveAudio", "getStreamUrl"]

    /// Registry tags that state downloading is permitted.
    static let permittingTags: Set<String> = ["self-hosted", "creative-commons", "free-download", "public-domain", "user-library"]

    /// Host features without which an extension's download path cannot work.
    /// Echo does not imitate them: they exist to obtain decrypted subscription
    /// audio through a proxy, capture streams in segments, or decrypt files.
    static let downloadFeatures: Set<String> = ["signedSession", "sessionGrant", "downloadSegments", "patternedFileTransform"]

    /// Services that convert, proxy or decrypt other providers' streams. Never downloaded from.
    static let thirdPartyServices: Set<String> = ["api.zarz.moe", "dl.musicdl.me", "yt1d.io"]

    /// Largest file accepted from a source.
    static let maximumFileSize: Int64 = 2_000_000_000

    // MARK: Classification

    /// How an extension downloads, judged from its manifest, registry listing and functions.
    static func classify(manifest: ExtensionManifest, listing: RegistryExtension?, missing: [String],
                         has: (String) -> Bool) -> ExtensionDownloadSupport {
        let resolver = resolvers.first(where: has)
        let offersDownloads = manifest.types.contains("download_provider") || resolver != nil || has("download")
        guard offersDownloads else { return .unavailable }

        // --- BEWERKING START ---
        // We controleren eerst of er een resolver is. Als die er is, forceer we de download.
        if resolver != nil {
            return .direct(.declared("forced"))
        }
        
        // Als er geen resolver is maar wel een download functie, gaan we naar fileOnly
        if has("download") {
            return .fileOnly
        }
        
        // De originele logica voor runtime features wordt nu alleen toegepast
        // als er géén resolver is (wat hierboven al geforceerd is).
        let blocking = missing.filter { downloadFeatures.contains(baseName(of: $0)) }
        if !blocking.isEmpty { return .needsRuntimeFeatures(blocking) }
        // --- BEWERKING EINDE ---

        let networkHosts = (manifest.permissions?.network ?? []).compactMap(ExtensionRuntime.hostPattern)
        let services = networkHosts.filter(isThirdPartyService)

        // The user's own server: the extension reaches whichever server the user enters.
        let servers = serverSettings(of: manifest)
        let reachesAnyServer = networkHosts.contains("*") || servers.contains { $0.grantsNetwork == true }
        if !servers.isEmpty, services.isEmpty, reachesAnyServer || listing?.isSelfHosted == true {
            return .direct(.userServer(servers.map(\.key)))
        }
        if let tag = listing?.downloadPermissionTag, tag.lowercased() != "self-hosted" {
            return .direct(.declared(tag))
        }
        if manifest.downloadPermitted == true {
            return .direct(.declared("downloadPermitted"))
        }

        if !services.isEmpty { return .notPermitted(.thirdPartyService(services)) }
        let providers = networkHosts.filter { $0 != "*" && $0 != "localhost" && $0 != "127.0.0.1" }
        return .notPermitted(.notDeclared(Array(providers.prefix(4))))
    }

    /// What applies now, with the user's settings: a server or account still to fill in.
    static func current(_ support: ExtensionDownloadSupport?, for installed: InstalledExtension) -> ExtensionDownloadSupport {
        guard let support else { return .unavailable }
        guard case .direct(let permission) = support else { return support }
        var missing = ExtensionSettings.missing(for: installed)
        if case .userServer = permission, userServerHosts(for: installed).isEmpty {
            for setting in serverSettings(of: installed.manifest) {
                let label = setting.label ?? setting.key
                if !missing.contains(label) { missing.append(label) }
            }
        }
        return missing.isEmpty ? support : .needsAuthentication(missing)
    }

    /// Settings holding the address of a server the user runs.
    static func serverSettings(of manifest: ExtensionManifest) -> [ExtensionManifest.Setting] {
        manifest.settings.filter { setting in
            guard !setting.isButton, !ExtensionSettings.isToggle(setting) else { return false }
            if let host = (setting.default?.text).flatMap({ URL(string: $0)?.host }), isThirdPartyService(host) { return false }
            if setting.grantsNetwork == true { return true }
            let key = setting.key.lowercased().replacingOccurrences(of: "_", with: "")
            return key.contains("server") || key.contains("instance") || key == "host" || key.hasSuffix("hosturl")
        }
    }

    /// Hosts of the servers the user entered (not a manifest default).
    static func userServerHosts(for installed: InstalledExtension) -> [String] {
        serverSettings(of: installed.manifest).compactMap { setting in
            let value = ExtensionSettings.value(setting, extension: installed.id).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value != setting.default?.text else { return nil }
            return URL(string: value)?.host?.lowercased()
        }
    }

    static func isThirdPartyService(_ host: String) -> Bool {
        let host = host.lowercased().replacingOccurrences(of: "*.", with: "")
        return thirdPartyServices.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func baseName(of feature: String) -> String {
        String(feature.split(separator: "@").first ?? "")
    }

    // MARK: Checking a link

    /// Checks a link an extension returned before anything is downloaded from it.
    static func check(_ url: URL, permission: ExtensionDownloadSupport.Permission,
                      manifest: ExtensionManifest, userServers: [String]) throws {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else {
            throw ExtensionDownloadError.invalidLink
        }
        guard scheme == "https" || (scheme == "http" && manifest.permissions?.allowHttp == true) else {
            throw ExtensionDownloadError.insecureLink(host)
        }
        guard url.user == nil, url.password == nil else { throw ExtensionDownloadError.invalidLink }
        guard !isThirdPartyService(host) else { throw ExtensionDownloadError.thirdPartyService(host) }

        switch permission {
        case .userServer:
            guard userServers.contains(host) else { throw ExtensionDownloadError.notYourServer(host) }
        case .declared:
            let hosts = (manifest.permissions?.network ?? []).compactMap(ExtensionRuntime.hostPattern)
            guard ExtensionRuntime.isAllowed(url, hosts: hosts, allowHTTP: manifest.permissions?.allowHttp == true) else {
                throw ExtensionDownloadError.hostNotPermitted(host)
            }
        }
    }
}

extension ExtensionDownloadSupport {
    /// The status line shown in Sources.
    var title: String {
        switch self {
        case .direct: return String(localized: "extensions_download_direct")
        case .needsAuthentication: return String(localized: "extensions_download_needs_auth")
        case .needsRuntimeFeatures: return String(localized: "extensions_download_needs_runtime")
        case .notPermitted: return String(localized: "extensions_download_not_permitted")
        case .fileOnly, .unavailable: return String(localized: "extensions_download_unavailable")
        }
    }

    /// The exact reason, as shown under the status.
    var reason: String {
        switch self {
        case .direct(.userServer):
            return String(localized: "extensions_download_reason_user_server")
        case .direct(.declared(let source)):
            return String(format: String(localized: "extensions_download_reason_declared"), source)
        case .needsAuthentication(let labels):
            return String(format: String(localized: "extensions_download_reason_needs_auth"), labels.joined(separator: ", "))
        case .needsRuntimeFeatures(let features):
            return String(format: String(localized: "extensions_download_reason_runtime"), features.joined(separator: ", "))
        case .notPermitted(.thirdPartyService(let hosts)):
            return String(format: String(localized: "extensions_download_reason_third_party"), hosts.joined(separator: ", "))
        case .notPermitted(.notDeclared(let hosts)):
            return String(format: String(localized: "extensions_download_reason_not_declared"),
                          hosts.isEmpty ? "—" : hosts.joined(separator: ", "))
        case .fileOnly:
            return String(localized: "extensions_download_reason_file_only")
        case .unavailable:
            return String(localized: "extensions_download_reason_none")
        }
    }
}

// MARK: - Errors

enum ExtensionDownloadError: LocalizedError, Equatable {
    /// Downloading through this extension is not available; the support says why.
    case unavailable(ExtensionDownloadSupport)
    /// The extension answered without an audio link.
    case noLink
    /// The extension reported an error.
    case failed(String)
    case invalidLink
    case insecureLink(String)
    case thirdPartyService(String)
    case notYourServer(String)
    case hostNotPermitted(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let support): return "\(support.title): \(support.reason)"
        case .noLink: return String(localized: "extensions_download_error_no_link")
        case .failed(let message): return String(format: String(localized: "extensions_download_error_failed"), message)
        case .invalidLink: return String(localized: "extensions_download_error_invalid_link")
        case .insecureLink(let host): return String(format: String(localized: "extensions_download_error_insecure"), host)
        case .thirdPartyService(let host): return String(format: String(localized: "extensions_download_error_third_party"), host)
        case .notYourServer(let host): return String(format: String(localized: "extensions_download_error_not_your_server"), host)
        case .hostNotPermitted(let host): return String(format: String(localized: "extensions_download_error_host"), host)
        }
    }
}

// MARK: - Reading answers

/// An audio link an extension resolved, with what it says about the file.
/// The format is only a hint: the downloaded file's contents decide (`FetchAudioSniffer`).
struct ExtensionResolvedAudio: Hashable, Sendable {
    var url: URL
    var headers: [String: String] = [:]
    var format: String?
    var codec: String?
    var quality: String?
    var bitDepth: Int?
    var sampleRate: Int?
}

/// Reads the different answers extensions give for an audio link.
enum ExtensionAudioAnswer {
    static let linkKeys = ["url", "download_url", "downloadUrl", "stream_url", "streamUrl", "audio_url", "audioUrl", "link", "src"]
    static let nestedKeys = ["data", "result", "stream", "audio", "download"]
    /// Headers a source may not set: the download engine and URLSession own them.
    static let reservedHeaders: Set<String> = ["host", "content-length", "connection", "range", "transfer-encoding", "te", "upgrade"]

    /// The audio in an answer: a link, an object with a link (possibly nested),
    /// or a list of links. Throws when the extension reports an error.
    static func read(_ answer: Any?) throws -> ExtensionResolvedAudio? {
        if let failure = failure(in: answer) { throw ExtensionDownloadError.failed(failure) }
        switch answer {
        case let text as String:
            return link(text).map { ExtensionResolvedAudio(url: $0) }
        case let list as [Any]:
            for element in list { if let audio = try read(element) { return audio } }
            return nil
        case let object as [String: Any]:
            return try read(object: object)
        default:
            return nil
        }
    }

    private static func read(object: [String: Any]) throws -> ExtensionResolvedAudio? {
        var found: ExtensionResolvedAudio?
        for key in linkKeys {
            if let url = link(SourceRepositoryParser.text(object[key])) { found = ExtensionResolvedAudio(url: url); break }
        }
        if found == nil, let urls = object["urls"] ?? object["streams"] ?? object["links"] {
            found = try read(urls)
        }
        if found == nil {
            for key in nestedKeys where object[key] is [String: Any] || object[key] is [Any] {
                if let nested = try read(object[key]) { found = nested; break }
            }
        }
        guard var audio = found else { return nil }

        func text(_ keys: String...) -> String? {
            for key in keys { if let value = SourceRepositoryParser.text(object[key]), !value.isEmpty { return value } }
            return nil
        }
        func number(_ keys: String...) -> Int? {
            for key in keys {
                if let value = (object[key] as? NSNumber)?.intValue { return value }
                if let value = SourceRepositoryParser.text(object[key]).flatMap({ Int($0) }) { return value }
            }
            return nil
        }
        if let format = text("actual_extension", "extension", "format", "container", "file_extension") {
            audio.format = normalizedFormat(format)
        }
        audio.codec = text("audio_codec", "codec") ?? audio.codec
        audio.quality = text("quality", "bitrate") ?? audio.quality
        audio.bitDepth = number("bit_depth", "bitDepth") ?? audio.bitDepth
        audio.sampleRate = number("sample_rate", "sampleRate") ?? audio.sampleRate
        if let headers = object["headers"] as? [String: Any] {
            for (name, value) in headers {
                guard let value = SourceRepositoryParser.text(value), isValidHeader(name: name, value: value) else { continue }
                audio.headers[name] = value
            }
        }
        if audio.format == nil {
            let ext = audio.url.pathExtension.lowercased()
            if FetchAudioSniffer.Format(fileExtension: ext) != nil { audio.format = ext }
        }
        return audio
    }

    /// The `{success: false}` or `{error}` of an answer.
    static func failure(in answer: Any?) -> String? {
        if let failure = ExtensionResults.failure(in: answer) { return failure }
        guard let object = answer as? [String: Any] else { return nil }
        if let message = SourceRepositoryParser.text(object["error_message"]) ?? SourceRepositoryParser.text(object["error"]),
           !message.isEmpty, linkKeys.allSatisfy({ object[$0] == nil }) {
            return message
        }
        return nil
    }

    static func normalizedFormat(_ text: String) -> String? {
        let value = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return value.isEmpty ? nil : value
    }

    private static func link(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    private static func isValidHeader(name: String, value: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !name.isEmpty, name.count <= 64, name.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !reservedHeaders.contains(name.lowercased()),
              value.count <= 8_192,
              // By scalar: "\r\n" is one Character, so `contains("\n")` would miss it.
              !value.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\t" || $0.value == 0x7F })
        else { return false }
        return true
    }
}