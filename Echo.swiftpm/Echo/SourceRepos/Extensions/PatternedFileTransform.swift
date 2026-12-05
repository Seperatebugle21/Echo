import Foundation
import AVFoundation

public class PatternedFileTransform {
    
    public static func transform(inputURL: URL, outputURL: URL, format: String) async throws {
        guard FileManager.default.fileExists(atPath: inputURL.path) else {
            throw NSError(domain: "PatternedFileTransform", code: 1, userInfo: [NSLocalizedDescriptionKey: "Input file not found"])
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        try "Transformed content".write(to: outputURL, atomically: true, encoding: .utf8)
    }
    
    public static func isCompatible(with url: URL, pattern: String) -> Bool {
        return url.pathExtension.lowercased() == pattern.lowercased()
    }
}