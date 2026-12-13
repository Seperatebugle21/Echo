import Foundation

struct Playlist: Identifiable, Codable {
    
    let id: UUID
    var name: String
    var songIDs: [UUID]
    
    var imageData: Data?
    var smartDefinition: SmartPlaylistDefinition? = nil
    var builtinCoverID: String? = nil
    var automaticNameKey: String? = nil
    var smartOverrides: [UUID: SmartSongOverride]? = nil
    /// The Echo Online shared playlist this playlist follows.
    var onlineID: UUID? = nil
    /// The playlist on the account (Echo Online → Playlists on all devices) this one is kept in step with.
    var accountID: UUID? = nil
    /// The account playlist's songs in order, as last synced: also those this device has not downloaded.
    var accountTracks: [OnlineTrack]? = nil

    func displayName(language: String? = nil) -> String {
        guard let automaticNameKey else { return name }
        return EchoLocalization.string(automaticNameKey, language: language, fallback: name)
    }
    
}
