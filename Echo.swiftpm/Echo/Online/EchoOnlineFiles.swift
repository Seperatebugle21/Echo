import AVFoundation
import CryptoKit
import UIKit

// ============================================================
// MARK: - Echo Online: photos, covers and the live room's song
// ============================================================
//
// Profile photos, shared playlist covers and the song a live room plays go to
// the "echo" bucket in Supabase Storage (see Documentation/EchoOnline.sql).

enum OnlineImages {
    /// Small on purpose, to keep the free storage free: photos 256 px, covers 400 px.
    static let avatarSide: CGFloat = 256
    static let coverSide: CGFloat = 400

    /// A square JPEG, filled and centred, `side` pixels wide, at a modest quality.
    static func square(_ data: Data, side: CGFloat, quality: CGFloat = 0.6) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = side / min(image.size.width, image.size.height)
        let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let result = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
        return result.jpegData(compressionQuality: quality)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

enum OnlineAudioExport {
    struct Prepared: Sendable {
        let url: URL
        let ext: String
        let mime: String
        /// A converted copy that is removed after uploading.
        let temporary: Bool
    }

    /// Formats every Echo plays as they are; anything else (lossless included) becomes AAC 256 kbps.
    private static let streamable: [String: String] = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "mp4": "audio/mp4"]

    /// The file as listeners stream it: lossless (FLAC, ALAC, WAV, AIFF) and other formats
    /// are converted to AAC 256 kbps, which sounds like MP3 320 at a smaller size.
    static func prepare(_ source: URL) async -> Prepared {
        let ext = source.pathExtension.lowercased()
        if let mime = streamable[ext], !(await isLossless(source)) {
            return Prepared(url: source, ext: ext, mime: mime, temporary: false)
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("echo-room-\(UUID().uuidString).m4a")
        do {
            try await toAAC(source, out)
            return Prepared(url: out, ext: "m4a", mime: "audio/mp4", temporary: true)
        } catch {
            try? FileManager.default.removeItem(at: out)
            // Converting failed: the original still plays for listeners whose Echo can read it.
            return Prepared(url: source, ext: ext.isEmpty ? "m4a" : ext, mime: streamable[ext] ?? "application/octet-stream", temporary: false)
        }
    }

    /// ALAC inside an .m4a file.
    private static func isLossless(_ source: URL) async -> Bool {
        guard ["m4a", "mp4"].contains(source.pathExtension.lowercased()) else { return false }
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let formats = try? await track.load(.formatDescriptions) else { return false }
        return formats.contains { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatAppleLossless }
    }

    private final class Once: @unchecked Sendable {
        private var done = false
        private let lock = NSLock()
        func first() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    private static func toAAC(_ source: URL, _ out: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw CocoaError(.fileReadCorruptFile) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CocoaError(.fileReadCorruptFile) }
        reader.add(output)

        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        let writer = try AVAssetWriter(outputURL: out, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 256_000,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)

        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let once = Once()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "echo.online.export")) {
                while input.isReadyForMoreMediaData {
                    if reader.status == .reading, let buffer = output.copyNextSampleBuffer() {
                        if !input.append(buffer) { reader.cancelReading() }
                    } else {
                        input.markAsFinished()
                        if once.first() { continuation.resume() }
                        return
                    }
                }
            }
        }
        await writer.finishWriting()
        guard reader.status != .failed, writer.status == .completed else {
            throw writer.error ?? reader.error ?? CocoaError(.fileWriteUnknown)
        }
    }

    // MARK: Listening without the song: a cached copy of the host's file

    static var cacheFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("EchoRoom", isDirectory: true)
    }

    /// Fetches the room's song once into the cache (not into the library) and returns the file.
    static func cached(_ link: String) async throws -> URL {
        guard let url = URL(string: link) else { throw URLError(.badURL) }
        try FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let file = cacheFolder.appendingPathComponent(key(link) + "." + ext)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: temporary)
            throw URLError(.badServerResponse)
        }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file
    }

    /// Removes cached room songs, except the one playing.
    static func clearCache(keeping: URL? = nil) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheFolder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent != keeping?.lastPathComponent { try? FileManager.default.removeItem(at: file) }
    }

    static func key(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The same song id for the same stream, so the player knows it is already playing it.
    static func songID(_ link: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(link.utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
