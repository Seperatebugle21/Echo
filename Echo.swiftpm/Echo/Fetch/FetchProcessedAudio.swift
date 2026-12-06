import Foundation

struct FetchProcessedAudio {
    let fileURL: URL
    let title: String
    let artist: String
    let album: String?
    let artworkData: Data?
    /// Lyrics stored in the file, plain or LRC.
    var lyrics: String? = nil
}
