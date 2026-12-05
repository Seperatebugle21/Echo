import Foundation

/// Calls a source and reads its answer.
struct SourceRequester {
    let session: URLSession

    func search(_ entry: SourceEntry, values: [String: String]) async throws -> [SourceTrack] {
        if let item = entry.installed {
            return try await ExtensionHost.shared.search(item, query: values["query"] ?? "", sourceKey: entry.id)
        }
        guard let url = SourceRepositoryParser.render(entry.source.search.url, values) else {
            throw SourceRepositoryError.invalidSource(entry.source.name)
        }
        let data = try await fetch(url, headers: entry.source.headers)
        return SourceRepositoryParser.tracks(in: data, endpoint: entry.source.search, sourceKey: entry.id)
    }

    func resolve(_ track: SourceTrack, in entry: SourceEntry) async throws -> SourceTrack? {
        if let item = entry.installed {
            return try await ExtensionHost.shared.resolveAudio(track, in: item)
        }
        guard let endpoint = entry.source.resolve,
              let url = SourceRepositoryParser.render(endpoint.url, [
                "id": track.trackID, "title": track.title, "artist": track.artist,
                "album": track.album ?? "", "isrc": track.isrc ?? ""
              ])
        else { return nil }
        let data = try await fetch(url, headers: entry.source.headers)
        return SourceRepositoryParser.tracks(in: data, endpoint: endpoint, sourceKey: entry.id, inherited: track).first
    }

    private func fetch(_ url: URL, headers: [String: String]?) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              data.count <= 5_000_000 else { throw SourceRepositoryError.unreachable }
        return data
    }
}

/// Orders results by how well they match the song, dropping ones that do not.
enum SourceMatching {
    static func ranked(_ tracks: [SourceTrack], title: String, artist: String, album: String?, duration: Double?) -> [SourceTrack] {
        tracks.compactMap { track -> (SourceTrack, Double)? in
            guard var score = LyricsMatching.score(
                title: title, artist: artist, duration: duration ?? 0,
                candidateTitle: track.title, candidateArtist: track.artist, candidateDuration: track.duration)
            else { return nil }
            if let album, let other = track.album,
               LyricsMatching.normalized(album) == LyricsMatching.normalized(other) { score += 1 }
            if let format = track.format, ["flac", "alac", "wav", "aiff"].contains(format) { score += 0.5 }
            return (track, score)
        }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
    }
}
