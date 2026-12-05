import XCTest

/// Source repositories: reading the manifest, filling URLs, reading answers
/// with JSON paths, matching songs, and a search followed by a resolve call.
final class EchoSourceRepositoryTests: XCTestCase {

    private func json(_ text: String) -> Data { Data(text.utf8) }

    // MARK: - Manifest

    func testExampleRepositoryIsValid() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "example-sources", withExtension: "json"))
        let manifest = try SourceRepositoryParser.manifest(from: Data(contentsOf: url))
        XCTAssertEqual(manifest.sources.map(\.id), ["deezer", "lrclib", "jamendo"])
        XCTAssertEqual(manifest.sources[1].capabilities, [.lyrics])
        XCTAssertEqual(manifest.sources[2].search.fields.format, "flac")
    }

    func testInvalidRepositoriesAreRejected() {
        let source = #"{"id":"a","name":"A","capabilities":["search"],"search":{"url":"https://x.test/?q={query}","fields":{"title":"t"}}}"#
        XCTAssertNoThrow(try SourceRepositoryParser.manifest(from: json(#"{"echoSources":1,"name":"R","sources":[\#(source)]}"#)))
        XCTAssertThrowsError(try SourceRepositoryParser.manifest(from: json(#"{"echoSources":2,"name":"R","sources":[\#(source)]}"#))) {
            XCTAssertEqual($0 as? SourceRepositoryError, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try SourceRepositoryParser.manifest(from: json(#"{"echoSources":1,"name":"R","sources":[\#(source),\#(source)]}"#)),
                             "Duplicate source IDs")
        let file = source.replacingOccurrences(of: "https://x.test", with: "file:///etc")
        XCTAssertThrowsError(try SourceRepositoryParser.manifest(from: json(#"{"echoSources":1,"name":"R","sources":[\#(file)]}"#)),
                             "Only web URLs")
        XCTAssertThrowsError(try SourceRepositoryParser.manifest(from: json("<html></html>")))
    }

    // MARK: - URLs and paths

    func testTemplatesAreEncoded() {
        let url = SourceRepositoryParser.render("https://x.test/s?q={query}&a={album}&n={missing}", ["query": "AC/DC & Friends?", "album": "Café"])
        XCTAssertEqual(url?.absoluteString, "https://x.test/s?q=AC%2FDC%20%26%20Friends%3F&a=Caf%C3%A9&n=")
        XCTAssertNil(SourceRepositoryParser.render("ftp://x.test/{query}", ["query": "a"]))
    }

    func testPaths() throws {
        let object = try JSONSerialization.jsonObject(with: json(#"""
        {"data":{"items":[{"name":"one","files":[{"format":"MP3","url":"a.mp3"},{"format":"Flac","url":"a.flac"}]},{"name":"two"}]},"n":7}
        """#))
        XCTAssertEqual(SourceRepositoryParser.value(at: "data.items[0].name", in: object) as? String, "one")
        XCTAssertEqual(SourceRepositoryParser.value(at: "data.items[-1].name", in: object) as? String, "two")
        XCTAssertEqual(SourceRepositoryParser.value(at: "data.items[0].files[?format=flac].url", in: object) as? String, "a.flac")
        XCTAssertEqual(SourceRepositoryParser.text(SourceRepositoryParser.value(at: "$.n", in: object)), "7")
        XCTAssertNil(SourceRepositoryParser.value(at: "data.items[5].name", in: object))
        XCTAssertNil(SourceRepositoryParser.value(at: "data.missing.name", in: object))
    }

    // MARK: - Answers

    func testResultsAreRead() {
        let endpoint = SourceEndpoint(url: "https://x.test", items: "results", fields: SourceFields(
            id: "id", title: "name", artist: "artists[0].name", album: "album", artwork: "cover",
            audio: "file", audioURL: "https://cdn.test/{id}/{audio}", format: "codec", duration: "ms", durationUnit: "ms"))
        let tracks = SourceRepositoryParser.tracks(in: json(#"""
        {"results":[
          {"id":12,"name":"Morning","artists":[{"name":"Echo Band"}],"album":"First Light","cover":"https://img.test/c.jpg","file":"m.flac","codec":"FLAC","ms":185000},
          {"id":13,"artists":[{"name":"No Title"}]},
          {"id":14,"name":"Evening","artists":[],"cover":"javascript:alert(1)"}
        ]}
        """#), endpoint: endpoint, sourceKey: "repo#s")
        XCTAssertEqual(tracks.count, 2, "A result without a title is skipped")
        let first = tracks[0]
        XCTAssertEqual(first.trackID, "12")
        XCTAssertEqual(first.artist, "Echo Band")
        XCTAssertEqual(first.audioURL?.absoluteString, "https://cdn.test/12/m.flac")
        XCTAssertEqual(first.format, "flac")
        XCTAssertEqual(first.duration, 185)
        XCTAssertEqual(first.artworkURL?.host, "img.test")
        XCTAssertNil(tracks[1].artworkURL, "Only web URLs are used")
        XCTAssertNil(tracks[1].audioURL, "No audio value, no URL")
    }

    // MARK: - Matching

    func testMatchingPrefersRightSongAndLossless() {
        func track(_ title: String, _ artist: String, format: String? = nil, duration: Double? = nil) -> SourceTrack {
            SourceTrack(sourceKey: "s", trackID: UUID().uuidString, title: title, artist: artist, album: nil,
                        artworkURL: nil, audioURL: URL(string: "https://x.test/a"), format: format, duration: duration)
        }
        let ranked = SourceMatching.ranked([
            track("Morning (Live)", "Echo Band"),
            track("Other Song", "Echo Band"),
            track("Morning", "Someone Else"),
            track("Morning", "Echo Band", format: "mp3"),
            track("Morning", "Echo Band", format: "flac"),
            track("Morning", "Echo Band", format: "flac", duration: 300)
        ], title: "Morning", artist: "Echo Band", album: nil, duration: 185)
        XCTAssertEqual(ranked.map(\.format), ["flac", "mp3"], "Wrong version, song, artist and length are dropped")
    }

    // MARK: - Requests

    func testSearchThenResolve() async throws {
        StubProtocol.answers = [
            "/search": #"{"items":[{"id":"x1","title":"Morning","artist":"Echo Band"}]}"#,
            "/track/x1": #"{"title":"Morning","files":[{"q":"lossy","u":"https://cdn.test/x1.mp3"},{"q":"lossless","u":"https://cdn.test/x1.flac"}]}"#
        ]
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let requester = SourceRequester(session: URLSession(configuration: configuration))

        let manifest = try SourceRepositoryParser.manifest(from: json(#"""
        {"echoSources":1,"name":"R","sources":[{"id":"s","name":"S","capabilities":["search","audio"],
          "headers":{"X-Key":"mine"},
          "search":{"url":"https://api.test/search?q={query}","items":"items","fields":{"id":"id","title":"title","artist":"artist"}},
          "resolve":{"url":"https://api.test/track/{id}","fields":{"audio":"files[?q=lossless].u"}}}]}
        """#))
        let entry = SourceEntry(repository: SourceRepository(url: URL(string: "https://repo.test/r.json")!, manifest: manifest, updated: Date()),
                                source: manifest.sources[0])

        let found = try await requester.search(entry, values: ["query": "Echo Band Morning"])
        XCTAssertEqual(found.first?.trackID, "x1")
        XCTAssertNil(found.first?.audioURL)
        XCTAssertEqual(StubProtocol.lastHeaders["X-Key"], "mine")

        let first = try XCTUnwrap(found.first)
        let resolved = try await requester.resolve(first, in: entry)
        XCTAssertEqual(resolved?.audioURL?.absoluteString, "https://cdn.test/x1.flac")
        XCTAssertEqual(resolved?.format, "flac")
        XCTAssertEqual(resolved?.artist, "Echo Band", "Kept from the search result")
    }
}

private final class StubProtocol: URLProtocol {
    static var answers: [String: String] = [:]
    static var lastHeaders: [String: String] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastHeaders = request.allHTTPHeaderFields ?? [:]
        let path = request.url?.path ?? ""
        let body = Self.answers[path]
        let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((body ?? "").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
