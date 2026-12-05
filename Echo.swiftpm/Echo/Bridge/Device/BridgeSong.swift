// Adapted from ByeTunes by EduAlexxis (MIT License, https://github.com/EduAlexxis/ByeTunes).
// See Bridge/BridgeLicenses.swift for the full notice.

import Foundation
import os

/// Log lines for Bridge, kept in memory so the Bridge screen can show them
/// when something goes wrong, and sent to the unified log.
final class BridgeLog: @unchecked Sendable {
    private static let lock = NSLock()
    private static var lines: [String] = []
    private static let logger = Logger(subsystem: "com.echomusic.app", category: "Bridge")

    static func log(_ message: String) {
        logger.info("\(message, privacy: .public)")
        let stamp = Date().formatted(date: .omitted, time: .standard)
        lock.lock()
        lines.append("\(stamp) \(message)")
        if lines.count > 600 { lines.removeFirst(lines.count - 600) }
        lock.unlock()
    }

    static var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}

struct BridgeArtworkColors: Codable {
    var backgroundColor: String
    var primaryTextColor: String
    var secondaryTextColor: String
    var tertiaryTextColor: String
}

/// One song as it goes into the Music library: the local audio file and
/// everything the library database needs to know about it.
struct BridgeSong: Identifiable {
    let id = UUID()
    /// The Echo song this came from.
    var sourceID: UUID?

    var localURL: URL
    var title: String
    var artist: String
    var album: String
    var albumArtist: String?
    var genre: String
    var year: Int
    var durationMs: Int
    var fileSize: Int
    /// The file's name in the Music library's own folder (random, like iTunes).
    var remoteFilename: String
    var artworkData: Data?
    var appleMusicArtworkColors: BridgeArtworkColors? = nil
    var appleMusicAudioTraits: [String] = []
    var isMasteredForItunes: Bool = false
    var isAppleDigitalMaster: Bool = false
    var playbackAudioFormat: Int = 0
    var playbackCodecType: Int = 0
    var playbackCodecSubtype: Int = 0
    var playbackSampleRate: Double = 0
    var playbackBitRate: Int = 0
    var localFileHasDolbyAtmos: Bool = false
    var localFileHasSpatialAudio: Bool = false

    var trackNumber: Int?
    var trackCount: Int?
    var discNumber: Int?
    var discCount: Int?
    var lyrics: String?

    // Apple catalog identity. Bridge leaves these at 0, so songs stay your own
    // files and keep your lyrics; only the cover comes from Apple.
    var storeId: Int64 = 0
    var storefrontId: Int64 = 0
    var artistId: Int64 = 0
    var composerId: Int64 = 0
    var playlistId: Int64 = 0
    var genreStoreId: Int64 = 0
    var explicitRating: Int = 0
    var copyright: String?
    var xid: String?
    var releaseDate: Int = 0

    var customAlbumBackgroundColor: String? = nil

    var isDolbyAtmosCapable: Bool {
        localFileHasDolbyAtmos || appleMusicAudioTraits.contains { $0.caseInsensitiveCompare("atmos") == .orderedSame }
    }

    var hasSpatialAudioTrait: Bool {
        localFileHasSpatialAudio || appleMusicAudioTraits.contains { $0.caseInsensitiveCompare("spatial") == .orderedSame }
    }

    var hasAppleLosslessTrait: Bool {
        appleMusicAudioTraits.contains { trait in
            trait.caseInsensitiveCompare("lossless") == .orderedSame ||
            trait.caseInsensitiveCompare("hi-res-lossless") == .orderedSame ||
            trait.caseInsensitiveCompare("hires-lossless") == .orderedSame
        }
    }

    static func generateRemoteFilename(withExtension ext: String? = nil) -> String {
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        let randomName = String((0..<12).map { _ in letters.randomElement() ?? "A" })
        let e = ext.flatMap { $0.isEmpty ? nil : $0.lowercased() } ?? "mp3"
        return "\(randomName).\(e)"
    }

    static func generatePersistentId() -> Int64 {
        Int64.random(in: 1_000_000_000_000_000_000...Int64.max)
    }

    static func generateGroupingKey(_ text: String) -> Data {
        guard !text.isEmpty else { return Data() }

        var result = [UInt8]()
        for char in text.uppercased() {
            if char >= "A" && char <= "Z", let ascii = char.asciiValue {
                result.append(ascii - 64)
            } else if char == " " {
                result.append(0x04)
            } else if char == "/" {
                result.append(0x0A)
            }
        }
        return Data(result)
    }

    static func canonicalGenre(_ raw: String?) -> String {
        guard let raw else { return "Music" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Music" }

        let unknown: Set<String> = ["unknown", "unknown genre", "n/a", "na", "none", "null", "(null)"]
        return unknown.contains(trimmed.lowercased()) ? "Music" : trimmed
    }

    /// Plain lyrics for the Music app: no LRC timestamps, tags or section labels.
    static func cleanLyrics(_ rawLyrics: String, title: String? = nil, artist: String? = nil) -> String {
        var cleaned = rawLyrics.replacingOccurrences(of: #"\[([a-z]+):.*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        cleaned = cleaned.replacingOccurrences(of: #"<\d{1,2}:\d{2}(\.\d{1,3})?>"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\[\d{1,}:\d{2}([.:]\d{1,3})?\]"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\d+\s+Contributors"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\[[^\]]+\]"#, with: "", options: .regularExpression)

        var resultLines: [String] = []
        let noiseWords = ["lyrics", "letra", "contributors", "official", "video", "audio"]

        for line in cleaned.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if let last = resultLines.last, !last.isEmpty {
                    resultLines.append("")
                }
                continue
            }

            if let title, !title.isEmpty {
                let lowLine = trimmed.lowercased()
                let lowTitle = title.lowercased()
                if lowLine == lowTitle { continue }
                if lowLine.contains(lowTitle) {
                    var remainder = lowLine.replacingOccurrences(of: lowTitle, with: "")
                    for noise in noiseWords {
                        remainder = remainder.replacingOccurrences(of: noise, with: "")
                    }
                    let cleanRemainder = remainder.trimmingCharacters(in: .punctuationCharacters).trimmingCharacters(in: .whitespaces)
                    if cleanRemainder.isEmpty { continue }
                }
            }

            resultLines.append(trimmed)
        }

        return resultLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
