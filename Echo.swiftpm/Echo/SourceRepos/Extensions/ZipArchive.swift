import Compression
import Foundation

/// Reads the files of a ZIP archive (stored or deflated), as extension
/// packages use. Paths that leave the archive, encryption and ZIP64 are refused.
enum ZipArchive {
    enum ZipError: LocalizedError, Equatable {
        case notAZip
        case unsupported(String)
        case corrupt(String)
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notAZip: return "The package is not a ZIP archive."
            case .unsupported(let detail): return "The package uses an unsupported ZIP feature: \(detail)."
            case .corrupt(let name): return "The package is damaged (\(name))."
            case .tooLarge: return "The package is too large."
            }
        }
    }

    static let maximumEntries = 500
    static let maximumUncompressedSize = 50_000_000

    /// File name → contents. Folders are left out.
    static func files(in data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22, let end = endOfCentralDirectory(bytes) else { throw ZipError.notAZip }
        let count = Int(u16(bytes, end + 10))
        let directoryOffset = Int(u32(bytes, end + 16))
        guard count <= maximumEntries else { throw ZipError.tooLarge }
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw ZipError.unsupported("ZIP64") }

        var files: [String: Data] = [:]
        var total = 0
        var offset = directoryOffset
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, u32(bytes, offset) == 0x0201_4B50 else { throw ZipError.corrupt("directory") }
            let flags = u16(bytes, offset + 8)
            let method = u16(bytes, offset + 10)
            let crc = u32(bytes, offset + 16)
            let compressedSize = Int(u32(bytes, offset + 20))
            let size = Int(u32(bytes, offset + 24))
            let nameLength = Int(u16(bytes, offset + 28))
            let extraLength = Int(u16(bytes, offset + 30))
            let commentLength = Int(u16(bytes, offset + 32))
            let localOffset = Int(u32(bytes, offset + 42))
            guard offset + 46 + nameLength <= bytes.count else { throw ZipError.corrupt("name") }
            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            offset += 46 + nameLength + extraLength + commentLength

            if name.hasSuffix("/") { continue }
            guard flags & 0x1 == 0 else { throw ZipError.unsupported("encryption") }
            guard isSafe(name) else { throw ZipError.corrupt(name) }
            total += size
            guard total <= maximumUncompressedSize else { throw ZipError.tooLarge }

            guard localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x0403_4B50 else { throw ZipError.corrupt(name) }
            let start = localOffset + 30 + Int(u16(bytes, localOffset + 26)) + Int(u16(bytes, localOffset + 28))
            guard start + compressedSize <= bytes.count else { throw ZipError.corrupt(name) }
            let stored = Array(bytes[start..<(start + compressedSize)])

            let contents: [UInt8]
            switch method {
            case 0:
                contents = stored
            case 8:
                contents = try inflate(stored, size: size, name: name)
            default:
                throw ZipError.unsupported("compression method \(method)")
            }
            guard contents.count == size, crc32(contents) == crc else { throw ZipError.corrupt(name) }
            files[name] = Data(contents)
        }
        return files
    }

    private static func endOfCentralDirectory(_ bytes: [UInt8]) -> Int? {
        let lowest = max(0, bytes.count - 22 - 0xFFFF)
        var index = bytes.count - 22
        while index >= lowest {
            if u32(bytes, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func isSafe(_ name: String) -> Bool {
        !name.hasPrefix("/") && !name.contains("\\") && !name.split(separator: "/").contains("..")
    }

    private static func inflate(_ input: [UInt8], size: Int, name: String) throws -> [UInt8] {
        if size == 0 { return [] }
        var output = [UInt8](repeating: 0, count: size)
        let written = input.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                // COMPRESSION_ZLIB is raw DEFLATE, as stored in ZIP files.
                compression_decode_buffer(destination.baseAddress!, size, source.baseAddress!, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.corrupt(name) }
        return output
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    private static let crcTable: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}
