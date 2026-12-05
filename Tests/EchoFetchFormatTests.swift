import AudioToolbox
import AVFoundation
import UIKit
import XCTest

/// Fetch's output formats: lossless only from a lossless source, real
/// FLAC/ALAC/AAC files with tags, and the cover choice.
final class EchoFetchFormatTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fetch-format-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Sources

    /// Two seconds of a stereo tone, written with the given file settings.
    private func makeSource(_ name: String, settings: [String: Any], sampleRate: Double = 44_100) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let frames = AVAudioFrameCount(sampleRate * 2)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for frame in 0..<Int(frames) {
            let time = Double(frame) / sampleRate
            buffer.floatChannelData![0][frame] = Float(sin(2 * .pi * 440 * time) * 0.5)
            buffer.floatChannelData![1][frame] = Float(sin(2 * .pi * 660 * time) * 0.25)
        }
        try file.write(from: buffer)
        return url
    }

    private func wav(bits: Int = 16, sampleRate: Double = 44_100) throws -> URL {
        try makeSource("source-\(bits).wav", settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: bits,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ], sampleRate: sampleRate)
    }

    private func aac() throws -> URL {
        try makeSource("source.m4a", settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000
        ])
    }

    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    private func cover(_ side: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private let tags = FetchAudioEncoders.Tags(title: "Morning", artist: "Echo Band", album: "First Light", artwork: nil)

    // MARK: - Choice

    func testLosslessFormatsFallBackToMP3ForLossySource() async throws {
        let lossySource = try aac()
        let lossy = await FetchAudioEncoders.probe(lossySource)
        XCTAssertNotNil(lossy)
        XCTAssertNil(lossy?.losslessBitDepth)
        XCTAssertEqual(FetchFormat.flac.resolved(for: lossy), .mp3)
        XCTAssertEqual(FetchFormat.alac.resolved(for: lossy), .mp3)
        XCTAssertEqual(FetchFormat.aac.resolved(for: lossy), .aac)
        XCTAssertEqual(FetchFormat.mp3.resolved(for: lossy), .mp3)
        XCTAssertEqual(FetchFormat.flac.resolved(for: nil), .mp3, "An unreadable source is not lossless")

        let losslessSource = try wav()
        let lossless = await FetchAudioEncoders.probe(losslessSource)
        XCTAssertEqual(lossless?.losslessBitDepth, 16)
        XCTAssertEqual(FetchFormat.flac.resolved(for: lossless), .flac)
        XCTAssertEqual(FetchFormat.alac.resolved(for: lossless), .alac)

        let surround = FetchSourceAudio(formatID: kAudioFormatFLAC, formatFlags: AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData), channels: 6)
        XCTAssertEqual(surround.losslessBitDepth, 24)
        XCTAssertEqual(FetchFormat.flac.resolved(for: surround), .mp3, "More than two channels is not supported")
    }

    func testFormatIsRemembered() {
        let defaults = UserDefaults(suiteName: "fetch-format-\(UUID().uuidString)")!
        XCTAssertEqual(FetchFormat.stored(in: defaults), .mp3)
        defaults.set(FetchFormat.flac.rawValue, forKey: FetchFormat.defaultsKey)
        XCTAssertEqual(FetchFormat.stored(in: defaults), .flac)
        XCTAssertEqual(FetchFormat.flac.fileExtension, "flac")
        XCTAssertEqual(FetchFormat.alac.fileExtension, "m4a")
    }

    // MARK: - Files

    func testFLACIsBitExactAndTagged() async throws {
        let source = try wav()
        let destination = directory.appendingPathComponent("out.flac")
        let artwork = cover(600)
        let probed = await FetchAudioEncoders.probe(source)
        let info = try XCTUnwrap(probed)
        try await FetchAudioEncoders.encodeFLAC(
            source: source, destination: destination, sourceAudio: info,
            tags: .init(title: "Morning", artist: "Echo Band", album: "First Light", artwork: artwork),
            progress: { _ in })

        let data = try Data(contentsOf: destination)
        XCTAssertEqual(data.prefix(4), Data("fLaC".utf8))
        XCTAssertEqual(Set(FLACTags.comments(in: data)), ["TITLE=Morning", "ARTIST=Echo Band", "ALBUM=First Light"])
        XCTAssertNotNil(data.range(of: artwork), "Cover is embedded")

        let original = try samples(source)
        let encoded = try samples(destination)
        XCTAssertEqual(encoded.count, original.count)
        let difference = zip(original, encoded).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(difference, 1e-6, "FLAC is lossless")
    }

    func testFLACKeeps24BitAndSampleRate() async throws {
        let source = try wav(bits: 24, sampleRate: 48_000)
        let destination = directory.appendingPathComponent("hires.flac")
        let probed = await FetchAudioEncoders.probe(source)
        let info = try XCTUnwrap(probed)
        XCTAssertEqual(info.losslessBitDepth, 24)
        try await FetchAudioEncoders.encodeFLAC(source: source, destination: destination, sourceAudio: info, tags: tags, progress: { _ in })

        let probedOutput = await FetchAudioEncoders.probe(destination)
        let written = try XCTUnwrap(probedOutput)
        XCTAssertEqual(written.formatID, kAudioFormatFLAC)
        XCTAssertEqual(written.sampleRate, 48_000)
        XCTAssertEqual(written.losslessBitDepth, 24)
    }

    func testALACAndAACWriteTaggedM4A() async throws {
        let source = try wav()
        let info = await FetchAudioEncoders.probe(source)
        for (format, codec) in [(FetchFormat.alac, kAudioFormatAppleLossless), (.aac, kAudioFormatMPEG4AAC)] {
            let destination = directory.appendingPathComponent("out-\(format.rawValue).m4a")
            try await FetchAudioEncoders.encodeM4A(
                source: source, destination: destination, format: format, bitrate: 256,
                sourceAudio: info,
                tags: .init(title: "Morning", artist: "Echo Band", album: "First Light", artwork: cover(300)),
                progress: { _ in })

            let probed = await FetchAudioEncoders.probe(destination)
            let written = try XCTUnwrap(probed, format.title)
            XCTAssertEqual(written.formatID, codec, format.title)

            let asset = AVURLAsset(url: destination)
            let metadata = try await asset.load(.metadata)
            let title = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .iTunesMetadataSongName).first
            let titleValue = try await title?.load(.stringValue)
            XCTAssertEqual(titleValue, "Morning", format.title)
            let art = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .iTunesMetadataCoverArt).first
            let artValue = try await art?.load(.dataValue)
            XCTAssertNotNil(artValue, format.title)

            let duration = CMTimeGetSeconds(try await asset.load(.duration))
            XCTAssertEqual(duration, 2, accuracy: 0.1, format.title)
        }

        let lossless = try samples(directory.appendingPathComponent("out-alac.m4a"))
        let original = try samples(source)
        let difference = zip(original, lossless).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(difference, 1e-6, "ALAC is lossless")
    }

    // MARK: - Tags and covers

    func testRetaggingReplacesOldTagsAndKeepsAudio() throws {
        var file = Data("fLaC".utf8)
        file += [0x80, 0x00, 0x00, 0x22] + [UInt8](repeating: 7, count: 34) // last STREAMINFO
        let audio: [UInt8] = [0xFF, 0xF8, 0x01, 0x02, 0x03]
        file += audio

        let once = try XCTUnwrap(FLACTags.tagged(file, title: "One", artist: "A", album: nil, artwork: cover(64)))
        let twice = try XCTUnwrap(FLACTags.tagged(once, title: "Two", artist: "B", album: "C", artwork: nil))
        XCTAssertEqual(FLACTags.comments(in: twice), ["TITLE=Two", "ARTIST=B", "ALBUM=C"])
        XCTAssertEqual(Array(twice.suffix(audio.count)), audio)
        XCTAssertLessThan(twice.count, once.count, "The old cover is gone")
        XCTAssertNil(FLACTags.tagged(Data("ID3x".utf8), title: "", artist: "", album: nil, artwork: nil))
    }

    func testLargerCoverWins() {
        let small = cover(300)
        let large = cover(1200)
        XCTAssertEqual(FetchArtwork.pixelSize(large)?.width, 1200)
        XCTAssertEqual(FetchArtwork.larger(small, large), large)
        XCTAssertEqual(FetchArtwork.larger(large, small), large)
        XCTAssertEqual(FetchArtwork.larger(nil, small), small)
        XCTAssertEqual(FetchArtwork.larger(small, nil), small)
        XCTAssertTrue(FetchArtwork.isPNG(small))
    }
}
