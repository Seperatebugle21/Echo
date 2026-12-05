import Foundation

public struct PreparedContext {
    public let trackID: String
    public let streamURL: URL
    public let headers: [String: String]
    public let bitrate: Int
    
    public init(trackID: String, streamURL: URL, headers: [String: String], bitrate: Int) {
        self.trackID = trackID
        self.streamURL = streamURL
        self.headers = headers
        self.bitrate = bitrate
    }
}

public class PreparedContextFactory {
    
    public static func createForTrack(trackID: String, provider: String) async throws -> PreparedContext {
        let streamURL = URL(string: "https://stream.provider.com/\(trackID)")!
        let headers = ["Authorization": "Bearer \(UUID().uuidString)", "X-Provider": provider]
        
        return PreparedContext(
            trackID: trackID,
            streamURL: streamURL,
            headers: headers,
            bitrate: 320
        )
    }
}