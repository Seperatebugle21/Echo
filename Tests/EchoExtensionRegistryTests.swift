import XCTest

/// Extension registries (Mornye / SpotiFLAC style): registry adapters, the
/// package reader, compatibility rules, the JavaScript sandbox and — against
/// the real Mornye registry — fetching, checking, installing and using an extension.
final class EchoExtensionRegistryTests: XCTestCase {
    static let mornyeRegistry = URL(string: "https://raw.githubusercontent.com/mornyeapp/Mornye-Extension/main/registry.json")!

    private func json(_ text: String) -> Data { Data(text.utf8) }
    private let registryURL = URL(string: "https://example.test/registry.json")!

    // MARK: - Registry adapters

    func testEchoRepositoriesStillReadAsEchoSources() throws {
        let data = json(#"{"echoSources":1,"name":"R","sources":[{"id":"a","name":"A","capabilities":["search"],"search":{"url":"https://x.test/?q={query}","fields":{"title":"t"}}}]}"#)
        let repository = try SourceRegistryReader.repository(from: data, url: registryURL)
        XCTAssertEqual(repository.registryFormat, .echoSources)
        XCTAssertEqual(repository.manifest.sources.map(\.id), ["a"])
        XCTAssertNil(repository.extensions)
    }

    func testOldSavedRepositoriesStillDecode() throws {
        // repositories.json as saved before registries existed: no format, no extensions.
        let saved = json(#"{"url":"https://x.test/r.json","updated":0,"manifest":{"echoSources":1,"name":"R","sources":[]}}"#)
        let repository = try JSONDecoder().decode(SourceRepository.self, from: saved)
        XCTAssertEqual(repository.registryFormat, .echoSources)
    }

    func testExtensionRegistryIsRead() throws {
        let data = json("""
        {"version":1,"updated_at":"2026-01-01","extensions":[
          {"id":"one","name":"one","display_name":"One","version":"1.2.0","description":"First","download_url":"https://cdn.test/one.sflx",
           "sha256":"\(String(repeating: "ab", count: 32))","category":"metadata","tags":["self-hosted"],"min_app_version":"5.0.0"},
          {"id":"two","name":"two","version":"0.1","downloadUrl":"packages/two.sflx","checksum":"sha256:\(String(repeating: "CD", count: 32))"},
          {"id":"one","name":"duplicate","version":"9","download_url":"https://cdn.test/dup.sflx"},
          {"id":"bad","version":"1","download_url":"ftp://cdn.test/bad.sflx"}
        ]}
        """)
        let repository = try SourceRegistryReader.repository(from: data, url: URL(string: "https://raw.githubusercontent.com/owner/repo/main/registry.json")!)
        XCTAssertEqual(repository.registryFormat, .extensionRegistry)
        XCTAssertEqual(repository.manifest.name, "owner/repo")
        XCTAssertTrue(repository.manifest.sources.isEmpty)
        let extensions = try XCTUnwrap(repository.extensions)
        XCTAssertEqual(extensions.map(\.id), ["one", "two"])
        XCTAssertEqual(extensions[0].name, "One")
        XCTAssertEqual(extensions[0].sha256, String(repeating: "ab", count: 32))
        XCTAssertTrue(extensions[0].isSelfHosted)
        XCTAssertEqual(extensions[1].downloadURL.absoluteString,
                       "https://raw.githubusercontent.com/owner/repo/main/packages/two.sflx")
        XCTAssertEqual(extensions[1].sha256, String(repeating: "cd", count: 32))
        XCTAssertFalse(extensions[1].isSelfHosted)
    }

    func testUnknownAndInvalidFilesAreReported() {
        XCTAssertThrowsError(try SourceRegistryReader.repository(from: json("<html>"), url: registryURL)) {
            XCTAssertEqual($0 as? SourceRepositoryError, .notJSON)
        }
        XCTAssertThrowsError(try SourceRegistryReader.repository(from: json(#"{"plugins_v2":[],"name":"x"}"#), url: registryURL)) {
            XCTAssertEqual($0 as? SourceRepositoryError, .unknownFormat("name, plugins_v2"))
        }
        XCTAssertThrowsError(try SourceRegistryReader.repository(
            from: json(#"{"extensions":[{"id":"x","download_url":"ftp://x.test/a"}]}"#), url: registryURL)) {
            XCTAssertEqual($0 as? SourceRepositoryError, .noExtensions)
        }
    }

    func testVersionsCompareNumerically() {
        XCTAssertTrue(ExtensionVersion.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(ExtensionVersion.isNewer("2", than: "1.99"))
        XCTAssertTrue(ExtensionVersion.isNewer("v1.2.1", than: "1.2"))
        XCTAssertFalse(ExtensionVersion.isNewer("1.2.0", than: "1.2"))
        XCTAssertFalse(ExtensionVersion.isNewer("1.0.0", than: "1.0.1"))
    }

    // MARK: - Packages

    static let tinyPackage = "UEsDBBQAAAAIAMF0hV1s1GzAlgAAANwAAAANAAAAbWFuaWZlc3QuanNvbkWOTQqDMBCF7/LWEuzWQ3TVnUiZ6lCCmoSZqSWIdzfBQpfzvZ95OwKtjA7mQ0aDyWtaKN8v+LjgxqI+hgJurnVtIZZT0XusbDSR0TNJ3PzEUrQlix/1T4YGiWX1WjsU3Y7A9o0y1wJK3tXXzlgNw9FA2Qp4F2O/Y+Zct8WZQ22mFy911u++VkBNSgA1OgobOpMPH8NxAlBLAwQUAAAACADBdIVdud1sqfIAAADcAgAACAAAAGluZGV4Lmpz7Y+xasNADIb3PoW4KQFD7EAyOFOTGlpIs9RLCSEcd3J8JD6nOpnGGL97dXRJ+wQdqk3S/+v7RXhygZGKG6MPrvWTAQJqMnVJ2pxDDlXnDcsCJh8J+CkMQMgdedgP4GwOKlMy1w3mIAJNLPfEtlePMldrdUjAdqTjiWMji2WWpmkCjrE5cn8Vm+KIUjAeVjAmUCGbetuTMz/od2SJ2HtTfpu3L7vi+Pa+2xRPArw4j5EuEpYspWvwVfpsEZmfLVlp1LNTEfRLs5zPF3eidY8xEowSCsbp6mE2g6u21vkThBYsVhfNCKEm589B/oHbf/2p+gJQSwMEFAAAAAgAwXSFXQAAAAACAAAAAAAAAAcAAABmb2xkZXIvAwBQSwMEFAAAAAgAwXSFXTPzgkAGAAAABAAAAAcAAABMSUNFTlNF83EP8AEAUEsBAhQDFAAAAAgAwXSFXWzUbMCWAAAA3AAAAA0AAAAAAAAAAAAAAIABAAAAAG1hbmlmZXN0Lmpzb25QSwECFAMUAAAACADBdIVdud1sqfIAAADcAgAACAAAAAAAAAAAAAAAgAHBAAAAaW5kZXguanNQSwECFAMUAAAACADBdIVdAAAAAAIAAAAAAAAABwAAAAAAAAAAABAA/UHZAQAAZm9sZGVyL1BLAQIUAxQAAAAIAMF0hV0z84JABgAAAAQAAAAHAAAAAAAAAAAAAACAAQACAABMSUNFTlNFUEsFBgAAAAAEAAQA2wAAACsCAAAAAA=="

    func testZipArchiveReadsDeflatedPackages() throws {
        let files = try ZipArchive.files(in: try XCTUnwrap(Data(base64Encoded: Self.tinyPackage)))
        XCTAssertEqual(Set(files.keys), ["manifest.json", "index.js", "LICENSE"])
        XCTAssertEqual(String(decoding: try XCTUnwrap(files["LICENSE"]), as: UTF8.self), "LGPL")
        XCTAssertTrue(String(decoding: try XCTUnwrap(files["index.js"]), as: UTF8.self).hasPrefix("registerExtension"))
    }

    func testZipArchiveRefusesUnsafePathsAndJunk() throws {
        let evil = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAAAMF0hV0fKKpnAgAAAAIAAAALAAAALi4vZXZpbC50eHRub1BLAQIUAxQAAAAAAMF0hV0fKKpnAgAAAAIAAAALAAAAAAAAAAAAAACAAQAAAAAuLi9ldmlsLnR4dFBLBQYAAAAAAQABADkAAAArAAAAAAA="))
        XCTAssertThrowsError(try ZipArchive.files(in: evil)) {
            XCTAssertEqual($0 as? ZipArchive.ZipError, .corrupt("../evil.txt"))
        }
        XCTAssertThrowsError(try ZipArchive.files(in: Data("not a zip at all, just text".utf8))) {
            XCTAssertEqual($0 as? ZipArchive.ZipError, .notAZip)
        }
    }

    func testPackageChecksumIsVerified() throws {
        let archive = try XCTUnwrap(Data(base64Encoded: Self.tinyPackage))
        let package = try ExtensionPackage(archive: archive, expectedSHA256: ExtensionPackage.sha256(archive))
        XCTAssertEqual(package.manifest.name, "tiny")
        XCTAssertEqual(package.manifest.types, ["metadata_provider", "lyrics_provider"])
        XCTAssertEqual(package.manifest.settings.first?.secret, true)
        XCTAssertThrowsError(try ExtensionPackage(archive: archive, expectedSHA256: String(repeating: "0", count: 64))) {
            XCTAssertEqual($0 as? ExtensionPackage.PackageError, .checksumMismatch)
        }
    }

    // MARK: - Compatibility

    private func manifest(_ text: String) throws -> ExtensionManifest {
        try JSONDecoder().decode(ExtensionManifest.self, from: json(text))
    }

    private func listing(tags: [String] = []) -> RegistryExtension {
        RegistryExtension(id: "x", name: "X", version: "1", summary: nil, author: nil,
                          downloadURL: URL(string: "https://x.test/x.sflx")!, sha256: nil, iconURL: nil,
                          category: nil, tags: tags, minAppVersion: nil, updated: nil)
    }

    func testDeferredPreviewFeatureVersionIsRecognized() throws {
        let manifest = try manifest(#"{"name":"preview","requiredRuntimeFeatures":["deferredPreview@1"]}"#)
        XCTAssertEqual(ExtensionPackage.missingFeatures(of: manifest), [])
        let future = try manifest(#"{"name":"preview","requiredRuntimeFeatures":["deferredPreview@2"]}"#)
        XCTAssertEqual(ExtensionPackage.missingFeatures(of: future), ["deferredPreview@2"])
    }

    func testMissingRuntimeFeaturesTurnOffOnlyWhatNeedsThem() throws {
        let needs = try manifest(#"{"name":"x","type":["metadata_provider","download_provider"],"requiredRuntimeFeatures":["signedSession@3","sessionGrant@1"]}"#)
        let exports = ["searchTracks", "getAlbum", "getDownloadUrl"]
        let missing = ExtensionCompatibility.Note.missingRuntimeFeatures(["signedSession@3", "sessionGrant@1"])

        // Not tested yet: usable for metadata, never for downloads, even from a self-hosted registry.
        let untested = ExtensionCompatibility.assess(manifest: needs, listing: listing(tags: ["self-hosted"]), script: "", exports: exports)
        XCTAssertEqual(untested.status, .partial)
        XCTAssertEqual(untested.notes, [missing])
        XCTAssertEqual(untested.capabilities, [.search, .artwork])
        XCTAssertFalse(untested.features.contains(.audio))
        XCTAssertEqual(untested.download, .needsRuntimeFeatures(["signedSession@3", "sessionGrant@1"]))

        let worked = ExtensionCompatibility.assess(manifest: needs, listing: listing(), script: "", exports: exports, probe: .worked(5))
        XCTAssertEqual(worked.status, .partial)
        XCTAssertEqual(worked.notes, [missing, .searchWorked(5)])
        XCTAssertEqual(worked.features, [.search, .artwork, .album])

        let failed = ExtensionCompatibility.assess(manifest: needs, listing: listing(), script: "", exports: exports,
                                                   probe: .failed("signed session runtime is not available"))
        XCTAssertEqual(failed.status, .incompatible)
        XCTAssertEqual(failed.notes, [missing, .searchFailed("signed session runtime is not available")])
        XCTAssertTrue(failed.capabilities.isEmpty)
    }

    func testDownloadsFollowCapabilityAndPermissionNotATag() throws {
        let both = try manifest(#"{"name":"x","type":["metadata_provider","download_provider","lyrics_provider"],"settings":[{"key":"server","required":true}]}"#)
        let exports = ["customSearch", "getTrack", "getAlbum", "getArtist", "fetchLyrics", "getDownloadUrl"]

        // Nothing states it may download: it downloads from the hosts it declares.
        let service = ExtensionCompatibility.assess(manifest: both, listing: listing(), script: "", exports: exports)
        XCTAssertEqual(service.status, .compatible)
        XCTAssertTrue(service.features.contains(.audio))
        XCTAssertEqual(service.download, .direct(.extensionHosts))
        XCTAssertEqual(service.capabilities, [.search, .audio, .artwork, .lyrics])

        let ownServer = ExtensionCompatibility.assess(manifest: both, listing: listing(tags: ["self-hosted"]), script: "", exports: exports)
        XCTAssertEqual(ownServer.status, .compatible)
        XCTAssertEqual(ownServer.capabilities, [.search, .audio, .artwork, .lyrics])
        XCTAssertEqual(ownServer.notes, [.needsSettings(["server"])])
        XCTAssertEqual(ownServer.download, .direct(.userServer(["server"])))

        // A server the user enters, without any tag (any host may be reached).
        let anyServer = try manifest(#"{"name":"x","type":["download_provider"],"permissions":{"network":["*"],"allowHttp":true},"settings":[{"key":"server_url"},{"key":"username"}]}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: anyServer, listing: listing(), script: "", exports: ["searchTracks", "getAudioUrl"]).download,
                       .direct(.userServer(["server_url"])))

        // Declared by the registry or the manifest, for any resolver function.
        let archive = try manifest(#"{"name":"x","type":["download_provider"],"permissions":{"network":["files.archive.test"]}}"#)
        let tagged = ExtensionCompatibility.assess(manifest: archive, listing: listing(tags: ["Creative-Commons"]), script: "", exports: ["searchTracks", "resolveAudio"])
        XCTAssertEqual(tagged.download, .direct(.declared("Creative-Commons")))
        XCTAssertTrue(tagged.features.contains(.audio))
        XCTAssertEqual(tagged.status, .compatible)
        let declared = try manifest(#"{"name":"x","type":["download_provider"],"downloadPermitted":true,"permissions":{"network":["files.archive.test"]}}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: declared, listing: listing(), script: "", exports: ["searchTracks", "getStreamUrl"]).download,
                       .direct(.declared("downloadPermitted")))

        // A provider's own streaming service (JioSaavn): downloads from its declared hosts.
        let streaming = try manifest(#"{"name":"x","type":["download_provider"],"requiredRuntimeFeatures":["preparedContext@1"],"permissions":{"network":["www.jiosaavn.com","aac.saavncdn.com"]}}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: streaming, listing: listing(), script: "", exports: ["searchTracks", "getDownloadUrl"]).download,
                       .direct(.extensionHosts))

        // Services handing out decrypted subscription audio (converters are allowed), segmented capture, file-only downloads, none at all.
        let proxy = try manifest(#"{"name":"x","type":["download_provider"],"permissions":{"network":["music.youtube.com","api.zarz.moe","yt1d.io"]}}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: proxy, listing: listing(), script: "", exports: ["searchTracks", "getDownloadUrl", "download"]).download,
                       .notPermitted(.thirdPartyService(["api.zarz.moe"])))
        let converter = try manifest(#"{"name":"x","type":["download_provider"],"permissions":{"network":["music.youtube.com","yt1d.io"]}}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: converter, listing: listing(), script: "", exports: ["searchTracks", "getDownloadUrl"]).download,
                       .direct(.extensionHosts))
        let segments = try manifest(#"{"name":"x","type":["download_provider"],"requiredRuntimeFeatures":["preparedContext@1","downloadSegments@1"]}"#)
        XCTAssertEqual(ExtensionCompatibility.assess(manifest: segments, listing: listing(tags: ["creative-commons"]), script: "", exports: ["searchTracks", "getDownloadUrl"]).download,
                       .direct(.declared("creative-commons")))
        // An extension whose `download` writes the file itself (SoundCloud) downloads too.
        let writesFile = ExtensionCompatibility.assess(manifest: archive, listing: listing(tags: ["creative-commons"]), script: "", exports: ["searchTracks", "download"])
        XCTAssertEqual(writesFile.download, .direct(.declared("creative-commons")))
        XCTAssertTrue(writesFile.features.contains(.audio))
        let nothingToCall = ExtensionCompatibility.assess(manifest: archive, listing: listing(), script: "", exports: ["searchTracks"])
        XCTAssertEqual(nothingToCall.download, .fileOnly)
        XCTAssertEqual(nothingToCall.status, .partial)
        let metadata = try manifest(#"{"name":"x","type":["metadata_provider"]}"#)
        let none = ExtensionCompatibility.assess(manifest: metadata, listing: listing(), script: "", exports: ["searchTracks"])
        XCTAssertEqual(none.download, .unavailable)
        XCTAssertEqual(none.status, .compatible)

        let nothing = ExtensionCompatibility.assess(manifest: both, listing: listing(), script: "", exports: ["initialize"])
        XCTAssertEqual(nothing.status, .incompatible)
        XCTAssertTrue(nothing.notes.contains(.nothingUsable))
    }

    func testOldChecksStillDecode() throws {
        let old = #"{"status":"partial","features":["search"],"notes":[{"downloadNotAllowed":{}}]}"#
        let decoded = try JSONDecoder().decode(ExtensionCompatibility.self, from: json(old))
        XCTAssertNil(decoded.download)
        XCTAssertEqual(decoded.downloadSupport, .unavailable)
        let current = ExtensionCompatibility(status: .compatible, features: [.audio], notes: [], download: .direct(.userServer(["server_url"])))
        XCTAssertEqual(try JSONDecoder().decode(ExtensionCompatibility.self, from: JSONEncoder().encode(current)), current)
    }

    func testResolvedLinksAreChecked() throws {
        let server = try manifest(#"{"name":"x","permissions":{"network":["*"],"allowHttp":true}}"#)
        let user = ExtensionDownloadSupport.Permission.userServer(["server_url"])
        XCTAssertNoThrow(try ExtensionDownloadPolicy.check(URL(string: "http://jellyfin.test:8096/Items/1/Download?api_key=k")!,
                                                           permission: user, manifest: server, userServers: ["jellyfin.test"]))
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "https://cdn.other.test/a.flac")!,
                                                               permission: user, manifest: server, userServers: ["jellyfin.test"])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .notYourServer("cdn.other.test"))
        }
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "https://eu.api.zarz.moe/x")!,
                                                               permission: user, manifest: server, userServers: ["eu.api.zarz.moe"])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .thirdPartyService("eu.api.zarz.moe"))
        }
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "https://me:pw@jellyfin.test/a")!,
                                                               permission: user, manifest: server, userServers: ["jellyfin.test"]))
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "ftp://jellyfin.test/a")!,
                                                               permission: user, manifest: server, userServers: ["jellyfin.test"]))

        let archive = try manifest(#"{"name":"x","permissions":{"network":["*.archive.test"]}}"#)
        let declared = ExtensionDownloadSupport.Permission.declared("creative-commons")
        XCTAssertNoThrow(try ExtensionDownloadPolicy.check(URL(string: "https://files.archive.test/a.ogg")!,
                                                           permission: declared, manifest: archive, userServers: []))
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "http://files.archive.test/a.mp3")!,
                                                               permission: declared, manifest: archive, userServers: [])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .insecureLink("files.archive.test"))
        }
        XCTAssertThrowsError(try ExtensionDownloadPolicy.check(URL(string: "https://elsewhere.test/a.mp3")!,
                                                               permission: declared, manifest: archive, userServers: [])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .hostNotPermitted("elsewhere.test"))
        }
    }

    func testAudioAnswersOfDifferentShapesAreRead() throws {
        XCTAssertEqual(try ExtensionAudioAnswer.read("https://a.test/song.flac")?.url.absoluteString, "https://a.test/song.flac")
        XCTAssertNil(try ExtensionAudioAnswer.read(nil))
        XCTAssertNil(try ExtensionAudioAnswer.read(["success": true]))

        // JioSaavn's shape.
        let saavn = try XCTUnwrap(ExtensionAudioAnswer.read([
            "success": true, "url": "https://aac.saavncdn.test/x_320.mp4", "format": "m4a", "actual_extension": "m4a",
            "audio_codec": "aac", "quality": "320kbps",
        ] as [String: Any]))
        XCTAssertEqual(saavn.format, "m4a")
        XCTAssertEqual(saavn.codec, "aac")
        XCTAssertEqual(saavn.quality, "320kbps")

        // Nested, with headers: reserved and malformed ones are dropped.
        let nested = try XCTUnwrap(ExtensionAudioAnswer.read([
            "data": ["download_url": "https://a.test/stream?id=1", "container": ".FLAC", "bit_depth": 24, "sample_rate": "96000",
                     "headers": ["Authorization": "Bearer abc", "Host": "evil.test", "Bad Name": "x", "X-Note": "a\r\nInjected: 1"]],
        ] as [String: Any]))
        XCTAssertEqual(nested.url.host, "a.test")
        XCTAssertEqual(nested.headers, ["Authorization": "Bearer abc"])
        XCTAssertEqual(nested.format, "flac")
        XCTAssertEqual(nested.bitDepth, 24)
        XCTAssertEqual(nested.sampleRate, 96000)

        let list = try XCTUnwrap(ExtensionAudioAnswer.read(["urls": ["not a link", "https://a.test/b.opus"]] as [String: Any]))
        XCTAssertEqual(list.format, "opus")

        XCTAssertThrowsError(try ExtensionAudioAnswer.read(["success": false, "error": "Not found"] as [String: Any])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .failed("Not found"))
        }
        XCTAssertThrowsError(try ExtensionAudioAnswer.read(["error_message": "Premium required"] as [String: Any])) {
            XCTAssertEqual($0 as? ExtensionDownloadError, .failed("Premium required"))
        }
    }

    func testAudioIsRecognizedByItsContents() throws {
        func bytes(_ text: String, _ extra: [UInt8] = []) -> Data { Data(text.utf8) + Data(extra) + Data(count: 40) }
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("fLaC")), .audio(.flac))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("RIFF\u{0}\u{0}\u{0}\u{0}WAVEfmt ")), .audio(.wav))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("FORM\u{0}\u{0}\u{0}\u{0}AIFF")), .audio(.aiff))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("\u{0}\u{0}\u{0}\u{20}ftypM4A ")), .audio(.m4a))
        XCTAssertEqual(FetchAudioSniffer.sniff(Data([0xFF, 0xFB, 0x90, 0x64]) + Data(count: 40)), .audio(.mp3))
        XCTAssertEqual(FetchAudioSniffer.sniff(Data([0xFF, 0xF1, 0x50, 0x80]) + Data(count: 40)), .audio(.aac))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("OggS", Array(repeating: 0, count: 24)) + Data("OpusHead".utf8)), .audio(.opus))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("OggS", Array(repeating: 0, count: 24)) + Data("\u{1}vorbis".utf8)), .audio(.ogg))
        XCTAssertEqual(FetchAudioSniffer.sniff(Data([0x1A, 0x45, 0xDF, 0xA3]) + Data(count: 40)), .audio(.webm))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("  <!DOCTYPE html><html>")), .notAudio("HTML"))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes(#"{"error":"forbidden"}"#)), .notAudio("JSON"))
        XCTAssertEqual(FetchAudioSniffer.sniff(bytes("#EXTM3U\n")), .notAudio("HLS"))
        XCTAssertEqual(FetchAudioSniffer.sniff(Data([0x00, 0x01, 0x02, 0x03, 0x04])), .unknown)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        // FLAC behind an ID3 tag, served as .m4a: kept as FLAC.
        let tag = Data("ID3".utf8) + Data([3, 0, 0, 0, 0, 0, 20]) + Data(count: 20)
        let flac = folder.appendingPathComponent("song-source.m4a")
        try (tag + Data("fLaC".utf8) + Data(count: 100)).write(to: flac)
        let checked = try FetchAudioSniffer.verify(flac, claimed: "m4a")
        XCTAssertEqual(checked.pathExtension, "flac")
        XCTAssertTrue(FileManager.default.fileExists(atPath: checked.path))

        // MP3 claimed as FLAC stays MP3: lossy audio is never labelled lossless.
        let mp3 = folder.appendingPathComponent("lossy-source.flac")
        try (Data([0xFF, 0xFB, 0x90, 0x64]) + Data(count: 200)).write(to: mp3)
        XCTAssertEqual(try FetchAudioSniffer.verify(mp3, claimed: "flac").pathExtension, "mp3")
        XCTAssertFalse(FetchAudioSniffer.Format.mp3.isLossless)

        let page = folder.appendingPathComponent("page-source.mp3")
        try Data("<html><body>Sign in</body></html>".utf8).write(to: page)
        XCTAssertThrowsError(try FetchAudioSniffer.verify(page, claimed: "mp3")) {
            XCTAssertEqual($0 as? FetchAudioSniffer.SniffError, .notAudio("HTML"))
        }
        let vorbis = folder.appendingPathComponent("v-source.ogg")
        try (bytes("OggS", Array(repeating: 0, count: 24)) + Data("\u{1}vorbis".utf8)).write(to: vorbis)
        XCTAssertThrowsError(try FetchAudioSniffer.verify(vorbis, claimed: "ogg")) {
            XCTAssertEqual($0 as? FetchAudioSniffer.SniffError, .notDecodable("OGG"))
        }
        let empty = folder.appendingPathComponent("empty-source.mp3")
        try Data().write(to: empty)
        XCTAssertThrowsError(try FetchAudioSniffer.verify(empty, claimed: nil)) {
            XCTAssertEqual($0 as? FetchAudioSniffer.SniffError, .empty)
        }
    }

    func testCredentialsAreKeptOutOfTheLog() {
        let line = ExtensionRuntime.redacted(
            #"GET https://h.test/Items/1/Download?api_key=abc123&x=1 Authorization: Bearer eyJhbGciOi.sig {"password":"hunter22","AccessToken":"tok9876"} login as hunter22"#,
            secrets: ["hunter22"])
        XCTAssertFalse(line.contains("abc123"), line)
        XCTAssertFalse(line.contains("eyJhbGciOi"), line)
        XCTAssertFalse(line.contains("hunter22"), line)
        XCTAssertFalse(line.contains("tok9876"), line)
        XCTAssertTrue(line.contains("x=1"), line)
        XCTAssertTrue(line.contains("https://h.test/Items/1/Download"), line)
    }

    // MARK: - Sandbox

    private func runtime(_ script: String, network: [String] = [], storage: Bool = true) throws -> ExtensionRuntime {
        let hosts = network.map { "\"\($0)\"" }.joined(separator: ",")
        let manifest = try manifest(#"{"name":"t","permissions":{"network":[\#(hosts)],"storage":\#(storage)}}"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try ExtensionRuntime(id: "test.\(UUID().uuidString)", manifest: manifest, script: script,
                                    allowsFiles: false, directory: folder)
    }

    func testStreamCopyMovesJoinedSegmentsInsideTheExtensionFolder() async throws {
        let manifest = try manifest(#"{"name":"t","permissions":{"network":[]}}"#)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ext-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let files = folder.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try Data("joined".utf8).write(to: files.appendingPathComponent("song.m4a.sc-stream"))
        let extensionRuntime = try ExtensionRuntime(id: "test.\(UUID().uuidString)", manifest: manifest, script: """
        registerExtension({
          copy: function () { return ffmpeg.convert("song.m4a.sc-stream", "song.m4a", { codec: "copy" }); },
          encode: function () { return ffmpeg.convert("song.m4a", "song.mp3", { codec: "libmp3lame" }); },
          escape: function () { return ffmpeg.convert("song.m4a", "../outside.m4a", { codec: "copy" }); }
        });
        """, allowsFiles: true, directory: folder)

        let copied = try XCTUnwrap(try await extensionRuntime.call("copy") as? [String: Any])
        XCTAssertEqual(copied["success"] as? Bool, true)
        XCTAssertEqual(try String(contentsOf: files.appendingPathComponent("song.m4a"), encoding: .utf8), "joined")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.appendingPathComponent("song.m4a.sc-stream").path))

        let encoded = try XCTUnwrap(try await extensionRuntime.call("encode") as? [String: Any])
        XCTAssertEqual(encoded["success"] as? Bool, false)
        let escaped = try XCTUnwrap(try await extensionRuntime.call("escape") as? [String: Any])
        XCTAssertEqual(escaped["success"] as? Bool, false)
    }

    func testRuntimeGivesTheHostAPI() async throws {
        let extensionRuntime = try runtime("""
        registerExtension({
          run: function (a, b) {
            storage.set("k", { n: a + b });
            var u = new URL("../x/y?a=1&b=two#h", "https://h.test/p/q/r");
            return {
              sum: storage.get("k").n,
              missing: storage.get("nothing", "fallback"),
              md5: utils.md5("abc"),
              sha256: utils.sha256("abc"),
              hmac: utils.hmacSHA1([1, 2, 3], "message").length,
              b64: utils.base64Decode(utils.base64Encode("héllo")),
              similar: matching.compareStrings("Café del Mar", "cafe del mar"),
              url: u.href, b: u.searchParams.get("b"),
              qs: new URLSearchParams({ q: "a b", n: 2 }).toString()
            };
          },
          later: async function (value) {
            await new Promise(function (resolve) { setTimeout(resolve, 10); });
            return value * 2;
          },
          fails: function () { throw new Error("broken on purpose"); }
        });
        """)
        XCTAssertEqual(Set(extensionRuntime.exports), ["run", "later", "fails"])

        let answer = try await extensionRuntime.call("run", [2, 3]) as? [String: Any]
        let result = try XCTUnwrap(answer)
        XCTAssertEqual(result["sum"] as? Int, 5)
        XCTAssertEqual(result["missing"] as? String, "fallback")
        XCTAssertEqual(result["md5"] as? String, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(result["sha256"] as? String, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(result["hmac"] as? Int, 20)
        XCTAssertEqual(result["b64"] as? String, "héllo")
        XCTAssertEqual(result["similar"] as? Double, 1)
        XCTAssertEqual(result["url"] as? String, "https://h.test/p/x/y?a=1&b=two#h")
        XCTAssertEqual(result["b"] as? String, "two")
        XCTAssertEqual(result["qs"] as? String, "q=a%20b&n=2")

        let later = try await extensionRuntime.call("later", [21])
        XCTAssertEqual(later as? Int, 42)

        do {
            _ = try await extensionRuntime.call("fails")
            XCTFail("The script's error should be thrown")
        } catch let error as ExtensionRuntime.RuntimeError {
            guard case .script(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("broken on purpose"), message)
        }
        do {
            _ = try await extensionRuntime.call("absent")
            XCTFail("A missing function should be reported")
        } catch let error as ExtensionRuntime.RuntimeError {
            XCTAssertEqual(error, .missingFunction("absent"))
        }
    }

    func testRuntimeBlocksHostsOutsideThePermissions() async throws {
        let extensionRuntime = try runtime("""
        registerExtension({
          get: function (url) { var r = http.get(url); return { ok: r.ok, error: r.error || "" }; },
          write: function () { return file.download("https://allowed.test/a", "a.bin"); }
        });
        """, network: ["*.allowed.test"])
        let answer = try await extensionRuntime.call("get", ["https://evil.test/steal"]) as? [String: Any]
        XCTAssertEqual(answer?["ok"] as? Bool, false)
        XCTAssertTrue((answer?["error"] as? String ?? "").contains("not allowed"))
        let plain = try await extensionRuntime.call("get", ["http://api.allowed.test/"]) as? [String: Any]
        XCTAssertEqual(plain?["ok"] as? Bool, false, "http needs allowHttp")
        let write = try await extensionRuntime.call("write") as? [String: Any]
        XCTAssertEqual(write?["success"] as? Bool, false, "Only download extensions may write files")
    }

    func testHostPatterns() {
        let hosts = ["music.test", "*.cdn.test", "https://api.test/v1"].compactMap(ExtensionRuntime.hostPattern)
        XCTAssertEqual(hosts, ["music.test", "*.cdn.test", "api.test"])
        XCTAssertTrue(ExtensionRuntime.isAllowed(URL(string: "https://music.test/a")!, hosts: hosts, allowHTTP: false))
        XCTAssertTrue(ExtensionRuntime.isAllowed(URL(string: "https://img.cdn.test/a")!, hosts: hosts, allowHTTP: false))
        XCTAssertTrue(ExtensionRuntime.isAllowed(URL(string: "https://api.test/other")!, hosts: hosts, allowHTTP: false))
        XCTAssertFalse(ExtensionRuntime.isAllowed(URL(string: "https://evilmusic.test/")!, hosts: hosts, allowHTTP: false))
        XCTAssertFalse(ExtensionRuntime.isAllowed(URL(string: "https://cdn.test.evil.test/")!, hosts: hosts, allowHTTP: false))
        XCTAssertFalse(ExtensionRuntime.isAllowed(URL(string: "http://music.test/")!, hosts: hosts, allowHTTP: false))
        XCTAssertTrue(ExtensionRuntime.isAllowed(URL(string: "http://music.test/")!, hosts: hosts, allowHTTP: true))
        XCTAssertFalse(ExtensionRuntime.isAllowed(URL(string: "file:///etc/passwd")!, hosts: ["*"], allowHTTP: true))
    }

    // MARK: - Results

    func testResultsAreMapped() {
        let items = ExtensionResults.items(in: [
            ["id": "t1", "name": "Song", "artists": "A, B", "album_name": "LP", "duration_ms": 61000,
             "cover_url": "https://img.test/1.jpg", "item_type": "track", "isrc": "XX0000000001"],
            ["id": "al", "name": "LP", "artists": [["name": "A"]], "images": [["url": "https://img.test/2.jpg"]],
             "item_type": "album", "total_tracks": 9, "release_date": "2020-01-01"],
            ["id": "ar", "name": "A", "item_type": "artist"],
            ["name": "no id"],
        ] as [[String: Any]], sourceKey: "k")
        XCTAssertEqual(items.map(\.kind), [.track, .album, .artist])
        XCTAssertEqual(items[0].artist, "A, B")
        XCTAssertEqual(items[0].duration, 61)
        XCTAssertEqual(items[0].album, "LP")
        XCTAssertEqual(items[1].artist, "A")
        XCTAssertEqual(items[1].artworkURL?.absoluteString, "https://img.test/2.jpg")
        XCTAssertEqual(items[1].trackCount, 9)

        let lyrics = ExtensionResults.lyrics([
            "syncType": "LINE_SYNCED",
            "lines": [["startTimeMs": 1500, "words": "Hi"], ["startTimeMs": 62250, "words": "Bye"]],
        ] as [String: Any])
        XCTAssertEqual(lyrics?.synced, "[00:01.50]Hi\n[01:02.25]Bye")
        XCTAssertEqual(lyrics?.plain, "Hi\nBye")
        XCTAssertEqual(ExtensionResults.lyrics(["syncType": "UNSYNCED", "plainLyrics": "Words"] as [String: Any])?.plain, "Words")
        XCTAssertNil(ExtensionResults.lyrics(["syncType": "UNSYNCED", "lines": [Any](), "plainLyrics": ""] as [String: Any]))
        XCTAssertEqual(ExtensionResults.failure(in: ["success": false, "error": "nope"] as [String: Any]), "nope")
    }

    // MARK: - The real Mornye registry

    @MainActor
    private func liveStore() async throws -> (SourceRepositoryStore, SourceRepository) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("registry-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = SourceRepositoryStore(directory: folder)
        do {
            let repository = try await store.add(Self.mornyeRegistry.absoluteString)
            return (store, repository)
        } catch SourceRepositoryError.unreachable {
            throw XCTSkip("No network: the Mornye registry could not be fetched")
        }
    }

    @MainActor
    func testRealRegistryIsFetchedParsedAndChecked() async throws {
        let (store, repository) = try await liveStore()
        XCTAssertEqual(repository.registryFormat, .extensionRegistry)
        let extensions = try XCTUnwrap(repository.extensions)
        let ids = Set(extensions.map(\.id))
        print("Mornye registry: \(extensions.count) extensions: \(extensions.map { "\($0.id)@\($0.version)" }.joined(separator: ", "))")
        XCTAssertGreaterThanOrEqual(extensions.count, 10)
        for id in ["jellyfin", "apple-music", "deezer", "tidal-web", "qobuz-web"] {
            XCTAssertTrue(ids.contains(id), "\(id) is listed")
        }
        for listing in extensions {
            XCTAssertEqual(listing.downloadURL.scheme, "https", listing.id)
            XCTAssertNotNil(listing.sha256, "\(listing.id) has a checksum")
        }
        XCTAssertTrue(extensions.first { $0.id == "jellyfin" }?.isSelfHosted == true)

        // Downloads every package, verifies its checksum, reads the manifest and loads the script.
        await store.checkAll(in: repository)
        var report: [String] = []
        for listing in extensions {
            let check = try XCTUnwrap(store.check(for: listing, in: repository), listing.id)
            XCTAssertNil(check.error, "\(listing.id): \(check.error ?? "")")
            let compatibility = try XCTUnwrap(check.compatibility, listing.id)
            report.append("Extension check: \(listing.id): \(compatibility.status.rawValue) \(compatibility.features.map(\.rawValue)) "
                          + compatibility.notes.map(\.message).joined(separator: " | ")
                          + " || download: \(compatibility.downloadSupport)")
        }
        print(report.joined(separator: "\n"))

        func compatibility(_ id: String) throws -> ExtensionCompatibility {
            let listing = try XCTUnwrap(extensions.first { $0.id == id })
            return try XCTUnwrap(store.check(for: listing, in: repository)?.compatibility)
        }
        let jellyfin = try compatibility("jellyfin")
        XCTAssertNotEqual(jellyfin.status, .incompatible)
        XCTAssertEqual(Set(jellyfin.features), [.search, .artwork, .track, .album, .artist, .lyrics, .audio])

        let apple = try compatibility("apple-music")
        XCTAssertNotEqual(apple.status, .incompatible)
        XCTAssertTrue(apple.features.contains(.search))
        XCTAssertFalse(apple.features.contains(.audio))

        // Extensions asking for features Echo lacks: never downloads, and a real search decided the rest.
        for listing in extensions {
            let result = try compatibility(listing.id)
            guard result.notes.contains(where: { if case .missingRuntimeFeatures = $0 { return true }; return false }) else { continue }
            XCTAssertFalse(result.features.contains(.audio), listing.id)
            XCTAssertTrue(result.notes.contains {
                switch $0 {
                case .searchWorked, .searchEmpty, .searchFailed: return true
                default: return false
                }
            }, "\(listing.id) was test-searched")
        }
        // Beatport fetches even its search results through the signed proxy.
        let beatport = try compatibility("beatport")
        XCTAssertEqual(beatport.status, .incompatible)
        XCTAssertTrue(beatport.notes.contains { if case .searchFailed = $0 { return true }; return false })
        // Deezer only needs the signed session for downloading.
        let deezer = try compatibility("deezer")
        XCTAssertEqual(deezer.status, .partial)
        XCTAssertTrue(deezer.features.contains(.search))
        XCTAssertFalse(deezer.features.contains(.audio))

        // Downloading, judged per extension by capability and permission.
        XCTAssertEqual(jellyfin.download, .direct(.userServer(["server_url"])))
        XCTAssertEqual(deezer.download, .needsRuntimeFeatures(["signedSession@1", "sessionGrant@1", "patternedFileTransform@1"]))
        for id in ["amazon", "amzn", "tidal-web", "qobuz-web", "beatport"] where ids.contains(id) {
            guard case .needsRuntimeFeatures(let features) = try compatibility(id).downloadSupport else {
                return XCTFail("\(id): \(try compatibility(id).downloadSupport)")
            }
            XCTAssertTrue(features.contains { $0.hasPrefix("signedSession") }, id)
        }
        if ids.contains("soundcloud") {
            // It downloads through its own `download`, which writes the file from HLS segments.
            XCTAssertEqual(try compatibility("soundcloud").download, .direct(.extensionHosts))
        }
        if ids.contains("jiosaavn") {
            guard case .direct(.extensionHosts) = try compatibility("jiosaavn").downloadSupport else {
                return XCTFail("jiosaavn: \(try compatibility("jiosaavn").downloadSupport)")
            }
        }
        if ids.contains("ytmusic-spotiflac") {
            guard case .notPermitted(.thirdPartyService(let hosts)) = try compatibility("ytmusic-spotiflac").downloadSupport else {
                return XCTFail("ytmusic: \(try compatibility("ytmusic-spotiflac").downloadSupport)")
            }
            XCTAssertTrue(hosts.contains("api.zarz.moe"))
        }
        XCTAssertEqual(apple.download, .unavailable)
        // Downloading never makes an extension incompatible on its own.
        for listing in extensions {
            let result = try compatibility(listing.id)
            guard result.status == .incompatible else { continue }
            XCTAssertTrue(result.notes.contains {
                switch $0 {
                case .searchFailed, .scriptFailed, .nothingUsable: return true
                default: return false
                }
            }, listing.id)
        }
    }

    @MainActor
    func testRealJellyfinExtensionInstallsAndWorks() async throws {
        let (store, repository) = try await liveStore()
        let listing = try XCTUnwrap(repository.extensions?.first { $0.id == "jellyfin" })
        let installed = try await store.install(listing, from: repository)
        addTeardownBlock { await store.uninstall(installed) }
        XCTAssertEqual(store.installed.map(\.id), ["jellyfin"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: ExtensionFiles.script(for: "jellyfin").path))
        let entry = try XCTUnwrap(store.entries.first { $0.installed?.id == "jellyfin" })
        XCTAssertEqual(entry.source.capabilities, [.search, .audio, .artwork, .lyrics])
        XCTAssertEqual(ExtensionSettings.missing(for: installed), ["Server URL", "Username"])
        XCTAssertEqual(ExtensionDownloadPolicy.current(installed.compatibility.download, for: installed),
                       .needsAuthentication(["Server URL", "Username"]))

        // A Jellyfin server of our own, answered in-process.
        let settings = Dictionary(uniqueKeysWithValues: installed.manifest.settings.map { ($0.key, $0) })
        ExtensionSettings.set("http://jellyfin.test", for: try XCTUnwrap(settings["server_url"]), extension: "jellyfin")
        ExtensionSettings.set("me", for: try XCTUnwrap(settings["username"]), extension: "jellyfin")
        XCTAssertTrue(ExtensionSettings.missing(for: installed).isEmpty)
        XCTAssertEqual(ExtensionDownloadPolicy.current(installed.compatibility.download, for: installed),
                       .direct(.userServer(["server_url"])))
        XCTAssertEqual(ExtensionSettings.quality(for: installed), "ORIGINAL")
        ExtensionSettings.setQuality("MP3_320", for: installed)
        XCTAssertEqual(ExtensionSettings.quality(for: installed), "MP3_320")
        ExtensionSettings.setQuality("ORIGINAL", for: installed)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeJellyfin.self]
        let host = ExtensionHost(configuration: configuration)
        defer { Task { await host.stop("jellyfin") } }

        let found = try await host.search(installed, query: "Morning First Light", sourceKey: entry.id)
        let track = try XCTUnwrap(found.first { $0.kind == .track })
        XCTAssertEqual(track.title, "Morning")
        XCTAssertEqual(track.artist, "Echo Band")
        XCTAssertEqual(track.album, "First Light")
        XCTAssertEqual(track.duration, 185)
        XCTAssertEqual(track.artworkURL?.host, "jellyfin.test")
        let album = try XCTUnwrap(found.first { $0.kind == .album })
        XCTAssertTrue(found.contains { $0.kind == .artist })

        let info = try await host.track(installed, id: track.trackID, sourceKey: entry.id)
        XCTAssertEqual(info?.title, "Morning")

        let collection = try await host.collection(album, in: installed)
        XCTAssertEqual(collection?.tracks.map(\.title), ["Morning"])

        let lyrics = try await host.lyrics(installed, title: "Morning", artist: "Echo Band", album: nil, duration: 185,
                                           sourceKey: entry.id)
        XCTAssertEqual(lyrics?.syncedLyrics, "[00:01.00]Hello sun\n[00:03.50]Hello day")

        let audio = try await host.resolveAudio(track, in: installed)
        XCTAssertEqual(audio?.audioURL?.host, "jellyfin.test")
        XCTAssertEqual(audio?.audioURL?.path, "/Items/\(track.trackID)/Download")
        XCTAssertEqual(audio?.format, "flac")
        // Resolved afresh for every attempt, as Fetch does.
        let again = try await host.resolveDownload(track.trackID, in: installed)
        XCTAssertEqual(again.url, audio?.audioURL)

        let log = await host.log(for: "jellyfin")
        XCTAssertFalse(log.contains { $0.level == "error" }, log.map(\.message).joined(separator: "\n"))
        XCTAssertFalse(log.contains { $0.message.contains("api_key=tok") },
                       log.map(\.message).joined(separator: "\n"))
    }
}

/// Answers like a small Jellyfin server at http://jellyfin.test.
final class FakeJellyfin: URLProtocol {
    static let track = "a1" + String(repeating: "0", count: 30)
    static let album = "b1" + String(repeating: "0", count: 30)
    static let artist = "c1" + String(repeating: "0", count: 30)

    static let items: [[String: Any]] = [
        ["Id": track, "Type": "Audio", "Name": "Morning", "Artists": ["Echo Band"], "Album": "First Light",
         "AlbumArtist": "Echo Band", "RunTimeTicks": 1_850_000_000, "IndexNumber": 1, "AlbumId": album,
         "AlbumPrimaryImageTag": "tag1",
         "MediaSources": [["Path": "/music/Morning.flac", "Container": "flac",
                           "MediaStreams": [["Type": "Audio", "BitDepth": 24, "SampleRate": 96000]]]]],
        ["Id": album, "Type": "MusicAlbum", "Name": "First Light", "AlbumArtist": "Echo Band",
         "ImageTags": ["Primary": "tag1"], "ChildCount": 1],
    ]

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "jellyfin.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read) ?? Data()

        if url.path == "/Users/AuthenticateByName" {
            let login = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            if login?["Username"] as? String == "me" {
                return send(["AccessToken": "tok", "User": ["Id": "u1", "Name": "me"]])
            }
            return send(["error": "bad"], status: 401)
        }
        guard request.value(forHTTPHeaderField: "X-Emby-Token") == "tok" else { return send([:], status: 401) }
        switch url.path {
        case "/Items":
            if let ids = query["Ids"] {
                let wanted = Set(ids.split(separator: ",").map(String.init))
                return send(["Items": Self.items.filter { wanted.contains($0["Id"] as? String ?? "") }])
            }
            let term = query["SearchTerm"]?.lowercased() ?? ""
            var list = Self.items.filter { $0["Type"] as? String == query["IncludeItemTypes"] }
            if !term.isEmpty {
                list = list.filter { item in
                    let words = ((item["Name"] as? String ?? "") + " " + ((item["Artists"] as? [String]) ?? []).joined(separator: " "))
                        .lowercased().split(separator: " ")
                    return words.contains { term.contains($0) }
                }
            }
            if let parent = query["ParentId"] { list = list.filter { $0["AlbumId"] as? String == parent } }
            return send(["Items": list])
        case "/Artists":
            return send(["Items": [["Id": Self.artist, "Type": "MusicArtist", "Name": "Echo Band"]]])
        case "/Audio/\(Self.track)/Lyrics":
            return send(["Lyrics": [["Start": 10_000_000, "Text": "Hello sun"], ["Start": 35_000_000, "Text": "Hello day"]]])
        default:
            return send([:], status: 404)
        }
    }

    private func send(_ object: Any, status: Int = 200) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
