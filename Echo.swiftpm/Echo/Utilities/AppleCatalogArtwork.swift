import Foundation

/// Covers from Apple's catalog (the iTunes Search API, the same data Apple Music
/// shows). Looked up once per album, remembered on disk, and paced so Apple's
/// rate limit is not hit. Bridge and Fetch use it; when Apple has no match,
/// they keep Echo's own cover.
actor AppleCatalogArtwork {
    static let shared = AppleCatalogArtwork()

    /// The size stored URLs are written with; `cover(size:)` asks for another.
    private static let storedSize = "1200x1200bb"

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            let artistName: String?
            let collectionName: String?
            let trackName: String?
            let artworkUrl100: String?
        }
        let results: [Item]
    }

    /// Lookup key → artwork URL ("" means Apple has none).
    private var urls: [String: String]
    private var nextRequest = Date.distantPast
    private var blockedUntil = Date.distantPast
    private let storeURL: URL

    init() {
        storeURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BridgeArtwork-v1.json")
        urls = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: storeURL))) ?? [:]
    }

    /// Apple's cover for this song as JPEG data, or nil. `size` is the longest
    /// side in pixels; Apple serves at most its original.
    func cover(title: String, artist: String, album: String?, size: Int = 1200) async -> Data? {
        guard let stored = await artworkURL(title: title, artist: artist, album: album),
              let url = URL(string: stored.absoluteString.replacingOccurrences(of: Self.storedSize, with: "\(size)x\(size)bb"))
        else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count > 1_000 else { return nil }
        return data
    }

    func save() {
        if let data = try? JSONEncoder().encode(urls) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private func artworkURL(title: String, artist: String, album: String?) async -> URL? {
        let album = album?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let byAlbum = !album.isEmpty
        let key = byAlbum ? "album|\(Self.normalize(artist))|\(Self.normalize(album))"
                          : "song|\(Self.normalize(artist))|\(Self.normalize(title))"
        if let known = urls[key] { return known.isEmpty ? nil : URL(string: known) }

        var found: URL?
        if byAlbum {
            found = await search(term: "\(artist) \(album)", entity: "album", artist: artist, name: album, field: \.collectionName)
        }
        if found == nil {
            found = await search(term: "\(artist) \(title)", entity: "song", artist: artist, name: title, field: \.trackName)
        }
        // Only remember a miss when Apple actually answered.
        if let found {
            urls[key] = found.absoluteString
        } else if Date() >= blockedUntil {
            urls[key] = ""
        }
        return found
    }

    private func search(term: String, entity: String, artist: String, name: String,
                        field: KeyPath<SearchResponse.Item, String?>) async -> URL? {
        guard Date() >= blockedUntil else { return nil }
        let wait = nextRequest.timeIntervalSinceNow
        nextRequest = max(nextRequest, Date()).addingTimeInterval(1.5)
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if status == 403 || status == 429 {
            // Rate limited: use Echo's covers for a while.
            blockedUntil = Date().addingTimeInterval(60)
            return nil
        }
        guard status == 200, let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }

        let wantedArtist = Self.normalize(artist)
        let wantedName = Self.normalize(name)
        let match = decoded.results.first { item in
            guard let itemName = item[keyPath: field], let itemArtist = item.artistName else { return false }
            let artistMatches = Self.normalize(itemArtist).contains(wantedArtist) || wantedArtist.contains(Self.normalize(itemArtist))
            return artistMatches && Self.normalize(itemName) == wantedName
        }
        guard let small = match?.artworkUrl100 else { return nil }
        return URL(string: small.replacingOccurrences(of: "100x100bb", with: Self.storedSize))
    }

    /// Lowercased, without accents, brackets ("(Remastered)", "[Live]") or punctuation.
    static func normalize(_ value: String) -> String {
        var text = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        text = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+-\s+.*$"#, with: "", options: .regularExpression)
        let kept = text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(kept))
    }
}
