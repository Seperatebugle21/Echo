import Foundation

public class DeferredPreview {
    
    public static func generatePreview(for trackID: String) async throws -> URL {
        let previewURL = URL(fileURLWithPath: "/tmp/preview_\(trackID).m4a")
        try "Preview content".write(to: previewURL, atomically: true, encoding: .utf8)
        return previewURL
    }
}