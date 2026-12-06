import AVFoundation
import Foundation

// ============================================================
// MARK: - Lyrics inside audio files
// ============================================================
//
// Songtexts that travel with the file: ID3 USLT in MP3, ©lyr in M4A and a
// LYRICS comment in FLAC. Synchronised lyrics are stored as LRC text, with
// enhanced LRC word times (<mm:ss.xx>) when the source had them.

enum EmbeddedLyrics {

    /// Lyrics split into what Echo keeps: plain text, and LRC when timed.
    struct Parts: Equatable, Sendable {
        let plain: String?
        let synced: String?
    }

    /// Reads the lyrics stored in an audio file; nil when it has none.
    static func read(from url: URL) async -> String? {
        let found = await Task.detached(priority: .utility) { () -> (format: Kind, text: String?) in
            switch EmbeddedLyrics.kind(of: url) {
            case .id3: return (.id3, ID3Lyrics.read(from: url))
            case .flac: return (.flac, FLACLyrics.read(from: url))
            case .other: return (.other, nil)
            }
        }.value
        if let text = usable(found.text) { return text }
        guard found.format == .other else { return nil }
        return usable(await assetLyrics(url))
    }

    /// Stores lyrics in an MP3 file's ID3 tag. M4A and FLAC take them while
    /// they are written (FetchAudioEncoders.Tags).
    static func writeMP3(_ lyrics: String, to url: URL) throws {
        try ID3Lyrics.write(lyrics, to: url)
    }

    /// Text worth showing, with Windows line endings removed.
    static func usable(_ text: String?) -> String? {
        guard let text else { return nil }
        let clean = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let words = plainText(of: clean).filter { $0.isLetter || $0.isNumber }
        return words.isEmpty ? nil : clean
    }

    /// Splits lyrics into plain text and, when they carry line times, LRC.
    static func parts(of text: String) -> Parts {
        guard isSynced(text) else { return Parts(plain: text, synced: nil) }
        let plain = plainText(of: text)
        return Parts(plain: plain.isEmpty ? nil : plain, synced: text)
    }

    /// Whether some line starts with an LRC time such as [01:23.45].
    static func isSynced(_ text: String) -> Bool {
        text.range(of: #"(?m)^\s*\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]"#, options: .regularExpression) != nil
    }

    /// The words of LRC lyrics without times, tags or background vocals.
    static func plainText(of text: String) -> String {
        guard isSynced(text) else { return text }
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // [ar:…], [bg: …] and other tags are not sung lines.
            if line.range(of: #"^\[[A-Za-z][\w-]*:"#, options: .regularExpression) != nil { continue }
            var words = line
                .replacingOccurrences(of: #"\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#, with: "", options: .regularExpression)
            words = LyricsSpeaker.stripped(words)
            words = words.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if words.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(words)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    // MARK: Kinds

    private enum Kind: Sendable { case id3, flac, other }

    private static func kind(of url: URL) -> Kind {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .other }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 4)) ?? Data()
        if head.starts(with: [0x49, 0x44, 0x33]) { return .id3 }          // "ID3"
        if head.starts(with: [0x66, 0x4C, 0x61, 0x43]) { return .flac }   // "fLaC"
        return .other
    }

    private static func assetLyrics(_ url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        if let lyrics = try? await asset.load(.lyrics), !lyrics.isEmpty { return lyrics }
        let wanted: Set<AVMetadataIdentifier> = [.iTunesMetadataLyrics, .id3MetadataUnsynchronizedLyric]
        guard let formats = try? await asset.load(.availableMetadataFormats) else { return nil }
        for format in formats {
            guard let items = try? await asset.loadMetadata(for: format) else { continue }
            for item in items where item.identifier.map(wanted.contains) == true {
                if let text = try? await item.load(.stringValue), !text.isEmpty { return text }
            }
        }
        return nil
    }
}

extension MusicLibraryManager {

    /// Saves the lyrics stored in a song's file as the song's lyrics.
    func storeEmbeddedLyrics(_ text: String?, for song: Song) {
        guard let text = EmbeddedLyrics.usable(text) else { return }
        let parts = EmbeddedLyrics.parts(of: text)
        updateLyrics(for: song, lyrics: parts.plain, syncedLyrics: parts.synced, source: .embedded)
    }
}

/// The voice prefixes of multi-singer lyrics ("v1:", "v2:").
enum LyricsSpeaker {
    static func stripped(_ text: String) -> String {
        text.replacingOccurrences(of: #"^\s*v\d{1,2}:\s?"#, with: "", options: .regularExpression)
    }
}


// ============================================================
// MARK: - ID3
// ============================================================

private enum ID3Lyrics {

    struct Tag {
        let version: UInt8
        let flags: UInt8
        /// Bytes after the 10-byte header, as stored.
        let body: Data
        let totalSize: Int
    }

    static func tag(in handle: FileHandle) -> Tag? {
        guard let header = try? handle.read(upToCount: 10), header.count == 10,
              header.starts(with: [0x49, 0x44, 0x33]) else { return nil }
        let bytes = [UInt8](header)
        let size = syncsafe(bytes[6..<10])
        guard size > 0, size < 64 << 20,
              let body = try? handle.read(upToCount: size), body.count == size else { return nil }
        return Tag(version: bytes[3], flags: bytes[5], body: body, totalSize: 10 + size)
    }

    static func read(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let tag = tag(in: handle), tag.version == 3 || tag.version == 4 else { return nil }
        var texts: [String] = []
        for frame in frames(of: tag) where frame.id == "USLT" {
            if let data = frame.data, let text = lyricsText(data) { texts.append(text) }
        }
        // Timed lyrics first, then the longest.
        return texts.max { a, b in
            let (sa, sb) = (EmbeddedLyrics.isSynced(a), EmbeddedLyrics.isSynced(b))
            return sa != sb ? !sa : a.count < b.count
        }
    }

    struct Frame {
        let id: String
        /// Nil when the frame is compressed or encrypted.
        let data: Data?
        /// The frame as stored, header included.
        let raw: Data
    }

    static func frames(of tag: Tag) -> [Frame] {
        var body = [UInt8](tag.body)
        // Whole-tag unsynchronisation (ID3v2.3).
        if tag.flags & 0x80 != 0, tag.version == 3 { body = resynchronised(body) }
        var offset = 0
        if tag.flags & 0x40 != 0, body.count >= 4 {
            offset = tag.version == 4
                ? syncsafe(body[0..<4])
                : 4 + bigEndian(body[0..<4])
        }
        var frames: [Frame] = []
        while offset + 10 <= body.count {
            guard body[offset] != 0 else { break }   // padding
            let id = String(decoding: body[offset..<offset + 4], as: UTF8.self)
            let size = tag.version == 4
                ? syncsafe(body[offset + 4..<offset + 8])
                : bigEndian(body[offset + 4..<offset + 8])
            let format = body[offset + 9]
            let start = offset + 10
            guard size >= 0, start + size <= body.count else { break }
            var data = Array(body[start..<start + size])
            var readable = true
            if tag.version == 4 {
                if format & 0x0C != 0 { readable = false }             // compressed / encrypted
                if format & 0x01 != 0 { data = Array(data.dropFirst(4)) }
                if format & 0x02 != 0 || tag.flags & 0x80 != 0 { data = resynchronised(data) }
            } else if format & 0xC0 != 0 {
                readable = false
            }
            frames.append(Frame(id: id, data: readable ? Data(data) : nil, raw: Data(body[offset..<start + size])))
            offset = start + size
        }
        return frames
    }

    /// The lyrics in a USLT frame: encoding, language, description, text.
    static func lyricsText(_ data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count > 4 else { return nil }
        let encoding = bytes[0]
        var position = 4
        let wide = encoding == 1 || encoding == 2
        // Skip the description up to its terminator.
        if wide {
            while position + 1 < bytes.count, !(bytes[position] == 0 && bytes[position + 1] == 0) { position += 2 }
            position += 2
        } else {
            while position < bytes.count, bytes[position] != 0 { position += 1 }
            position += 1
        }
        guard position < bytes.count else { return nil }
        var text = Array(bytes[position...])
        // Drop a trailing terminator.
        if wide {
            while text.count >= 2, text[text.count - 1] == 0, text[text.count - 2] == 0 { text.removeLast(2) }
        } else {
            while text.last == 0 { text.removeLast() }
        }
        switch encoding {
        case 0: return String(bytes: text, encoding: .isoLatin1)
        case 1: return String(bytes: text, encoding: .utf16)
        case 2: return String(bytes: text, encoding: .utf16BigEndian)
        default: return String(bytes: text, encoding: .utf8)
        }
    }

    /// Replaces the file's lyrics frame with `lyrics`, keeping every other frame.
    static func write(_ lyrics: String, to url: URL) throws {
        let file = try Data(contentsOf: url)
        let handle = try FileHandle(forReadingFrom: url)
        let existing = tag(in: handle)
        try? handle.close()

        var version: UInt8 = 3
        var kept = Data()
        var audioStart = 0
        if let existing {
            // A tag this cannot rewrite safely stays as it is.
            guard existing.version == 3 || existing.version == 4,
                  existing.flags & 0x90 == 0 else { return }
            version = existing.version
            for frame in frames(of: existing) where frame.id != "USLT" { kept.append(frame.raw) }
            audioStart = existing.totalSize
        }

        var body: [UInt8] = []
        if version == 4 {
            body = [3] + Array("eng".utf8) + [0] + Array(lyrics.utf8)
        } else {
            var text = lyrics.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            text = [0xFF, 0xFE] + text
            body = [1] + Array("eng".utf8) + [0xFF, 0xFE, 0, 0] + text
        }
        var frame = Data("USLT".utf8)
        frame.append(contentsOf: version == 4 ? syncsafeBytes(body.count) : bigEndianBytes(body.count))
        frame.append(contentsOf: [0, 0])
        frame.append(contentsOf: body)

        // A little padding, so later tag edits need not rewrite the audio.
        let frames = kept + frame + Data(count: 1024)
        var output = Data([0x49, 0x44, 0x33, version, 0, 0])
        output.append(contentsOf: syncsafeBytes(frames.count))
        output.append(frames)
        output.append(file[audioStart...])
        try output.write(to: url, options: .atomic)
    }

    // MARK: Numbers

    static func syncsafe(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    }

    static func bigEndian(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 8 | Int($1) }
    }

    static func syncsafeBytes(_ value: Int) -> [UInt8] {
        [UInt8(value >> 21 & 0x7F), UInt8(value >> 14 & 0x7F), UInt8(value >> 7 & 0x7F), UInt8(value & 0x7F)]
    }

    static func bigEndianBytes(_ value: Int) -> [UInt8] {
        [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    /// Undoes ID3 unsynchronisation (FF 00 → FF).
    static func resynchronised(_ bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var previous: UInt8 = 0
        for byte in bytes {
            if previous == 0xFF, byte == 0 { previous = 0; continue }
            output.append(byte)
            previous = byte
        }
        return output
    }
}


// ============================================================
// MARK: - FLAC
// ============================================================

private enum FLACLyrics {

    static func read(from url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.read(upToCount: 4)) == Data([0x66, 0x4C, 0x61, 0x43]) else { return nil }
        var last = false
        while !last {
            guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return nil }
            let bytes = [UInt8](header)
            last = bytes[0] & 0x80 != 0
            let type = bytes[0] & 0x7F
            let length = Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
            if type == 4 {
                guard let block = try? handle.read(upToCount: length), block.count == length else { return nil }
                return lyrics(in: [UInt8](block))
            }
            guard let offset = try? handle.offset() else { return nil }
            do { try handle.seek(toOffset: offset + UInt64(length)) } catch { return nil }
        }
        return nil
    }

    private static func lyrics(in block: [UInt8]) -> String? {
        var position = 0
        func little32() -> Int? {
            guard position + 4 <= block.count else { return nil }
            defer { position += 4 }
            return Int(block[position]) | Int(block[position + 1]) << 8
                | Int(block[position + 2]) << 16 | Int(block[position + 3]) << 24
        }
        guard let vendor = little32(), vendor >= 0, position + vendor <= block.count else { return nil }
        position += vendor
        guard let count = little32() else { return nil }
        var found: [String: String] = [:]
        for _ in 0..<min(count, 10_000) {
            guard let size = little32(), size >= 0, position + size <= block.count else { break }
            let comment = String(decoding: block[position..<position + size], as: UTF8.self)
            position += size
            guard let equals = comment.firstIndex(of: "=") else { continue }
            let key = comment[..<equals].uppercased()
            if ["LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS", "UNSYNCED LYRICS"].contains(key) {
                found[key] = String(comment[comment.index(after: equals)...])
            }
        }
        let texts = found.values.filter { !$0.isEmpty }
        return texts.first(where: EmbeddedLyrics.isSynced) ?? found["LYRICS"] ?? texts.first
    }
}
