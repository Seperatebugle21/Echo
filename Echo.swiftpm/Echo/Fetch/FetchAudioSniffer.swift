import Foundation

/// Recognizes an audio file from its first bytes, not its name or the
/// server's content type, which sources often get wrong.
enum FetchAudioSniffer {
    enum Format: String, CaseIterable, Sendable {
        case flac, mp3, wav, aiff, m4a, aac, ogg, opus, webm

        /// The extension a file of this format is saved with.
        var fileExtension: String {
            switch self {
            case .aiff: return "aiff"
            default: return rawValue
            }
        }

        var isLossless: Bool { self == .flac || self == .wav || self == .aiff }

        /// Formats Echo's audio pipeline (AVFoundation) decodes on iOS.
        /// Ogg Vorbis and WebM are not; Ogg Opus only on recent systems.
        var isDecodable: Bool {
            switch self {
            case .ogg, .webm: return false
            default: return true
            }
        }

        init?(fileExtension: String) {
            switch fileExtension.lowercased() {
            case "flac": self = .flac
            case "mp3": self = .mp3
            case "wav", "wave": self = .wav
            case "aif", "aiff": self = .aiff
            case "m4a", "mp4", "alac": self = .m4a
            case "aac": self = .aac
            case "ogg", "oga": self = .ogg
            case "opus": self = .opus
            case "webm", "weba": self = .webm
            default: return nil
            }
        }
    }

    enum Verdict: Equatable, Sendable {
        case audio(Format)
        /// A web page or error message instead of audio.
        case notAudio(String)
        case unknown
    }

    /// Judges the first bytes of a file (64 bytes are enough).
    static func sniff(_ data: Data) -> Verdict {
        let bytes = [UInt8](data.prefix(64))
        guard bytes.count >= 4 else { return .unknown }

        func ascii(_ offset: Int, _ text: String) -> Bool {
            let expected = Array(text.utf8)
            guard bytes.count >= offset + expected.count else { return false }
            return Array(bytes[offset..<offset + expected.count]) == expected
        }

        if ascii(0, "fLaC") { return .audio(.flac) }
        if ascii(0, "ID3") {
            // An ID3 tag can sit in front of FLAC as well as MP3.
            return .audio(flacAfterID3(data) ? .flac : .mp3)
        }
        if ascii(0, "RIFF"), ascii(8, "WAVE") { return .audio(.wav) }
        if ascii(0, "FORM"), ascii(8, "AIFF") || ascii(8, "AIFC") { return .audio(.aiff) }
        if ascii(4, "ftyp") { return .audio(.m4a) }
        if ascii(0, "OggS") {
            let head = data.prefix(128)
            if head.range(of: Data("OpusHead".utf8)) != nil { return .audio(.opus) }
            if head.range(of: Data("fLaC".utf8)) != nil { return .audio(.flac) }
            return .audio(.ogg)
        }
        if bytes[0] == 0x1A, bytes[1] == 0x45, bytes[2] == 0xDF, bytes[3] == 0xA3 { return .audio(.webm) }
        if bytes[0] == 0xFF {
            // ADTS (AAC): layer bits 00; MPEG audio (MP3): layer bits not 00.
            if bytes[1] & 0xF6 == 0xF0 { return .audio(.aac) }
            if bytes[1] & 0xE0 == 0xE0, bytes[1] & 0x06 != 0 { return .audio(.mp3) }
        }

        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("<!doctype") || text.hasPrefix("<html") || text.hasPrefix("<?xml") || text.hasPrefix("<") {
            return .notAudio("HTML")
        }
        if text.hasPrefix("{") || text.hasPrefix("[") { return .notAudio("JSON") }
        if text.hasPrefix("#extm3u") { return .notAudio("HLS") }
        return .unknown
    }

    static func sniff(fileAt url: URL) -> Verdict {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .unknown }
        defer { try? handle.close() }
        // Large enough to step over an ID3 tag with artwork in front of FLAC.
        guard let data = try? handle.read(upToCount: 64), !data.isEmpty else { return .unknown }
        if case .audio(.mp3) = sniff(data), data.starts(with: Data("ID3".utf8)) {
            let size = id3Size(data)
            try? handle.seek(toOffset: UInt64(size))
            if let next = try? handle.read(upToCount: 4), next == Data("fLaC".utf8) { return .audio(.flac) }
            return .audio(.mp3)
        }
        return sniff(data)
    }

    /// Size of an ID3v2 tag including its header.
    private static func id3Size(_ data: Data) -> Int {
        let bytes = [UInt8](data.prefix(10))
        guard bytes.count == 10 else { return 0 }
        let size = Int(bytes[6] & 0x7F) << 21 | Int(bytes[7] & 0x7F) << 14 | Int(bytes[8] & 0x7F) << 7 | Int(bytes[9] & 0x7F)
        return 10 + size + (bytes[5] & 0x10 != 0 ? 10 : 0)
    }

    private static func flacAfterID3(_ data: Data) -> Bool {
        let size = id3Size(data)
        guard data.count >= size + 4 else { return false }
        return data.subdata(in: size..<size + 4) == Data("fLaC".utf8)
    }

    /// Checks a downloaded source file and gives it the extension of what it
    /// really is. Throws with the exact reason when it is not usable audio.
    static func verify(_ file: URL, claimed: String?) throws -> URL {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw SniffError.empty }
        guard size <= ExtensionDownloadPolicy.maximumFileSize else { throw SniffError.tooLarge }

        let format: Format
        switch sniff(fileAt: file) {
        case .audio(let found): format = found
        case .notAudio(let kind): throw SniffError.notAudio(kind)
        case .unknown:
            // Left to AVFoundation, which reports it if it cannot read the file.
            guard let claimed = claimed.flatMap(Format.init(fileExtension:)) else { return file }
            format = claimed
        }
        guard format.isDecodable else { throw SniffError.notDecodable(format.rawValue.uppercased()) }
        guard file.pathExtension.lowercased() != format.fileExtension else { return file }
        let renamed = file.deletingPathExtension().appendingPathExtension(format.fileExtension)
        try? FileManager.default.removeItem(at: renamed)
        try FileManager.default.moveItem(at: file, to: renamed)
        return renamed
    }

    enum SniffError: LocalizedError, Equatable {
        case empty, tooLarge
        case notAudio(String)
        case notDecodable(String)

        var errorDescription: String? {
            switch self {
            case .empty: return String(localized: "fetch_source_file_empty")
            case .tooLarge: return String(localized: "fetch_source_file_too_large")
            case .notAudio(let kind): return String(format: String(localized: "fetch_source_file_not_audio"), kind)
            case .notDecodable(let format): return String(format: String(localized: "fetch_source_file_not_decodable"), format)
            }
        }
    }
}
