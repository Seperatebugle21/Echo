import Foundation

// ============================================================
// MARK: - Which downloader Fetch uses
// ============================================================
//
// yt-dlp, Apify, or one of Mornye's download sources (such as Tidal or
// Qobuz). A song Mornye cannot get is downloaded with yt-dlp instead.

enum FetchDownloader: Hashable, Identifiable {
    case ytdlp
    case apify
    /// One of Mornye's download sources, by its id.
    case mornye(String)

    var id: String { storageKey }

    var isMornye: Bool {
        if case .mornye = self { return true }
        return false
    }

    /// Where the chosen Mornye source is saved; empty when yt-dlp or Apify is used.
    static let mornyeKey = "fetch.mornyeDownloadService"

    var storageKey: String {
        switch self {
        case .ytdlp: "ytdlp"
        case .apify: "apify"
        case .mornye(let id): "mornye:\(id)"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "ytdlp": self = .ytdlp
        case "apify": self = .apify
        default:
            guard storageKey.hasPrefix("mornye:"), storageKey.count > 7 else { return nil }
            self = .mornye(String(storageKey.dropFirst(7)))
        }
    }

    @MainActor
    var name: String {
        switch self {
        case .ytdlp: ApifyDownloadMethod.spotify.title
        case .apify: ApifyDownloadMethod.youtube.title
        case .mornye(let id): MornyeDownloader.shared.knownDownloadServices.first { $0.id == id }?.name ?? id
        }
    }

    /// The downloader in use.
    @MainActor
    static var current: FetchDownloader {
        get {
            if MornyePresenter.isIncluded,
               let id = UserDefaults.standard.string(forKey: mornyeKey), !id.isEmpty {
                return .mornye(id)
            }
            return ApifySettings.shared.downloadMethod == .youtube ? .apify : .ytdlp
        }
        set {
            switch newValue {
            case .ytdlp:
                UserDefaults.standard.set("", forKey: mornyeKey)
                ApifySettings.shared.downloadMethod = .spotify
            case .apify:
                UserDefaults.standard.set("", forKey: mornyeKey)
                ApifySettings.shared.downloadMethod = .youtube
            case .mornye(let id):
                UserDefaults.standard.set(id, forKey: mornyeKey)
                // yt-dlp takes over for songs Mornye cannot get.
                ApifySettings.shared.downloadMethod = .spotify
                Task { try? await MornyeDownloader.shared.setDownloadService(id) }
            }
        }
    }

    /// Every downloader that can be chosen right now.
    @MainActor
    static var available: [FetchDownloader] {
        var downloaders: [FetchDownloader] = [.ytdlp, .apify]
        if MornyePresenter.isIncluded {
            downloaders += MornyeDownloader.shared.knownDownloadServices.map { .mornye($0.id) }
        }
        return downloaders
    }
}


// ============================================================
// MARK: - Finding a song in Mornye
// ============================================================

extension MornyeDownloader {

    /// The track Mornye should download for a song found elsewhere in
    /// Fetch: the song as `service` lists it when that source can search,
    /// otherwise a description Mornye matches by Spotify id and name.
    func matchTrack(
        title: String,
        artist: String,
        album: String?,
        spotifyURL: URL?,
        coverURL: URL?,
        service: String
    ) async -> String {
        if (try? await ensureOverview())?.searchProviders.contains(where: { $0.id == service }) == true,
           let found = try? await search("\(artist) \(title)", provider: service, filter: nil),
           let match = found.first(where: { $0.kind == .track && Self.matches($0, title: title, artist: artist) }),
           let track = match.track {
            return track
        }

        var json: [String: Any] = [
            "id": Self.spotifyID(in: spotifyURL) ?? "",
            "name": title,
            "artistName": artist,
            "albumName": album ?? "",
            "duration": 0
        ]
        if let coverURL { json["coverUrl"] = coverURL.absoluteString }
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private func ensureOverview() async throws -> MornyeOverview {
        if let overview, overview.isReady { return overview }
        return try await loadOverview()
    }

    private static func spotifyID(in url: URL?) -> String? {
        guard let url else { return nil }
        let text = url.absoluteString
        if text.hasPrefix("spotify:track:") { return String(text.dropFirst(14)) }
        guard url.host?.contains("spotify.com") == true else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "track"), index + 1 < parts.count else { return nil }
        return parts[index + 1]
    }

    private static func matches(_ item: MornyeItem, title: String, artist: String) -> Bool {
        let wantedTitle = normalized(title)
        let foundTitle = normalized(item.title)
        guard !wantedTitle.isEmpty, !foundTitle.isEmpty,
              foundTitle.hasPrefix(wantedTitle) || wantedTitle.hasPrefix(foundTitle) else { return false }
        let wantedArtist = normalized(artist)
        let foundArtist = normalized(item.artist)
        return wantedArtist.isEmpty || foundArtist.isEmpty
            || foundArtist.contains(wantedArtist) || wantedArtist.contains(foundArtist)
            || Set(wantedArtist.split(separator: " ")).intersection(foundArtist.split(separator: " ")).count > 0
    }

    private static func normalized(_ text: String) -> String {
        // Drop "(feat. …)", "- Remastered" and the like before comparing.
        var base = text
        for marker in [" (", " [", " - "] {
            if let range = base.range(of: marker) { base = String(base[..<range.lowerBound]) }
        }
        return base
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .trimmingCharacters(in: .whitespaces)
    }
}
