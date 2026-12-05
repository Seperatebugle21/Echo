import Foundation

/// Download audio-segmenten voor streaming.
public class DownloadSegments {
    
    public static func download(streamURL: URL, segmentCount: Int, segmentDuration: TimeInterval) async throws -> [URL] {
        var segments: [URL] = []
        for i in 0..<segmentCount {
            let segmentURL = URL(fileURLWithPath: "/tmp/segment_\(i).m4a")
            try "Segment \(i) content".write(to: segmentURL, atomically: true, encoding: .utf8)
            segments.append(segmentURL)
        }
        return segments
    }
    
    public static func streamSegments(segments: [URL]) async throws {
        for segmentURL in segments {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}