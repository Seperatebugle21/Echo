import AudioToolbox
import Foundation
import ImageIO

/// The file format Fetch saves a song in.
enum FetchFormat: String, CaseIterable, Identifiable {
    case mp3
    case aac
    case alac
    case flac

    static let defaultsKey = "fetchAudioFormat"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mp3: return "MP3"
        case .aac: return "AAC"
        case .alac: return "ALAC"
        case .flac: return "FLAC"
        }
    }

    var fileExtension: String {
        switch self {
        case .mp3: return "mp3"
        case .aac, .alac: return "m4a"
        case .flac: return "flac"
        }
    }

    /// ALAC and FLAC only make sense from a lossless source: made from a
    /// lossy one they are larger files with the same sound.
    var isLossless: Bool {
        self == .alac || self == .flac
    }

    /// The format to write for a source. A lossless format falls back to MP3
    /// (at the chosen bitrate) when the source is not lossless stereo or mono.
    func resolved(for source: FetchSourceAudio?) -> FetchFormat {
        guard isLossless else { return self }
        guard let source, source.losslessBitDepth != nil, (1...2).contains(source.channels) else { return .mp3 }
        return self
    }

    static func stored(in defaults: UserDefaults = .standard) -> FetchFormat {
        defaults.string(forKey: defaultsKey).flatMap(FetchFormat.init(rawValue:)) ?? .mp3
    }
}

/// What a downloaded file contains, from its stream description.
struct FetchSourceAudio: Equatable {
    var formatID: AudioFormatID
    var formatFlags: AudioFormatFlags
    var bitsPerChannel: Int
    var sampleRate: Double
    var channels: Int

    init(formatID: AudioFormatID, formatFlags: AudioFormatFlags = 0, bitsPerChannel: Int = 0,
         sampleRate: Double = 44_100, channels: Int = 2) {
        self.formatID = formatID
        self.formatFlags = formatFlags
        self.bitsPerChannel = bitsPerChannel
        self.sampleRate = sampleRate
        self.channels = channels
    }

    init(_ description: AudioStreamBasicDescription) {
        self.init(formatID: description.mFormatID, formatFlags: description.mFormatFlags,
                  bitsPerChannel: Int(description.mBitsPerChannel),
                  sampleRate: description.mSampleRate, channels: Int(description.mChannelsPerFrame))
    }

    /// The bit depth to keep (16 or 24), or nil when the source is lossy.
    var losslessBitDepth: Int? {
        let bits: Int
        switch formatID {
        case kAudioFormatLinearPCM:
            bits = bitsPerChannel
        case kAudioFormatFLAC, kAudioFormatAppleLossless:
            // Both codecs store the source depth in the kAppleLosslessFormatFlag values.
            switch formatFlags {
            case AudioFormatFlags(kAppleLosslessFormatFlag_16BitSourceData): bits = 16
            case AudioFormatFlags(kAppleLosslessFormatFlag_20BitSourceData): bits = 20
            case AudioFormatFlags(kAppleLosslessFormatFlag_24BitSourceData): bits = 24
            case AudioFormatFlags(kAppleLosslessFormatFlag_32BitSourceData): bits = 32
            default: bits = 16
            }
        default:
            return nil
        }
        return bits > 16 ? 24 : 16
    }
}

/// Cover art helpers shared by the MP3, M4A and FLAC writers.
enum FetchArtwork {
    static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }

    static func pixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// The larger of two covers; the first wins a tie or when neither can be read.
    static func larger(_ first: Data?, _ second: Data?) -> Data? {
        guard let second else { return first }
        guard let first else { return second }
        let area = { (data: Data) in pixelSize(data).map { $0.width * $0.height } ?? 0 }
        return area(second) > area(first) ? second : first
    }
}

/// Writes title, artist, album and cover into a FLAC file's metadata blocks.
enum FLACTags {
    private static let streamInfo: UInt8 = 0
    private static let padding: UInt8 = 1
    private static let vorbisComment: UInt8 = 4
    private static let picture: UInt8 = 6

    /// The file with its tags replaced, or nil when `data` is not FLAC.
    static func tagged(_ data: Data, title: String, artist: String, album: String?, artwork: Data?, lyrics: String? = nil) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[0..<4] == [0x66, 0x4C, 0x61, 0x43] else { return nil } // "fLaC"

        var kept: [(type: UInt8, body: ArraySlice<UInt8>)] = []
        var offset = 4
        var last = false
        while !last {
            guard offset + 4 <= bytes.count else { return nil }
            last = bytes[offset] & 0x80 != 0
            let type = bytes[offset] & 0x7F
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let start = offset + 4
            guard start + length <= bytes.count else { return nil }
            if type != padding && type != vorbisComment && type != picture {
                kept.append((type, bytes[start..<start + length]))
            }
            offset = start + length
        }
        guard kept.first?.type == streamInfo else { return nil }

        var comments = ["TITLE=\(title)", "ARTIST=\(artist)"]
        if let album, !album.isEmpty { comments.append("ALBUM=\(album)") }
        if let lyrics, !lyrics.isEmpty { comments.append("LYRICS=\(lyrics)") }
        kept.append((vorbisComment, ArraySlice(vorbisCommentBody(comments))))
        if let artwork, !artwork.isEmpty, artwork.count < 0xFF_FF00 {
            kept.append((picture, ArraySlice(pictureBody(artwork))))
        }

        var output: [UInt8] = [0x66, 0x4C, 0x61, 0x43]
        for (index, block) in kept.enumerated() {
            let isLast = index == kept.count - 1
            output.append((isLast ? 0x80 : 0) | block.type)
            output += [UInt8(block.body.count >> 16 & 0xFF), UInt8(block.body.count >> 8 & 0xFF), UInt8(block.body.count & 0xFF)]
            output += block.body
        }
        output += bytes[offset...]
        return Data(output)
    }

    /// Reads the Vorbis comments back, for tests and checks.
    static func comments(in data: Data) -> [String] {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes[0..<4] == [0x66, 0x4C, 0x61, 0x43] else { return [] }
        var offset = 4
        var last = false
        while !last, offset + 4 <= bytes.count {
            last = bytes[offset] & 0x80 != 0
            let type = bytes[offset] & 0x7F
            let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let start = offset + 4
            guard start + length <= bytes.count else { return [] }
            if type == vorbisComment {
                var position = start
                func little32() -> Int {
                    defer { position += 4 }
                    return Int(bytes[position]) | Int(bytes[position + 1]) << 8 | Int(bytes[position + 2]) << 16 | Int(bytes[position + 3]) << 24
                }
                let vendorLength = little32()
                position += vendorLength
                let count = little32()
                return (0..<count).map { _ in
                    let size = little32()
                    defer { position += size }
                    return String(decoding: bytes[position..<position + size], as: UTF8.self)
                }
            }
            offset = start + length
        }
        return []
    }

    private static func vorbisCommentBody(_ comments: [String]) -> [UInt8] {
        var body: [UInt8] = []
        func little32(_ value: Int) { body += [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24 & 0xFF)] }
        let vendor = Array("Echo".utf8)
        little32(vendor.count)
        body += vendor
        little32(comments.count)
        for comment in comments {
            let utf8 = Array(comment.utf8)
            little32(utf8.count)
            body += utf8
        }
        return body
    }

    private static func pictureBody(_ artwork: Data) -> [UInt8] {
        var body: [UInt8] = []
        func big32(_ value: Int) { body += [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }
        let mime = Array((FetchArtwork.isPNG(artwork) ? "image/png" : "image/jpeg").utf8)
        let size = FetchArtwork.pixelSize(artwork)
        big32(3) // Front cover
        big32(mime.count)
        body += mime
        big32(0) // No description
        big32(size?.width ?? 0)
        big32(size?.height ?? 0)
        big32(24)
        big32(0)
        big32(artwork.count)
        body += artwork
        return body
    }
}
