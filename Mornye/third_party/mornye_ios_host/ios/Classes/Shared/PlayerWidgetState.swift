import Foundation

struct PlayerWidgetState: Codable {
    var id = ""
    var title = ""
    var artist = ""
    var album = ""
    var playing = false
    var canPlay = false
    var canPrevious = false
    var canNext = false
    var background: UInt32 = 0xff292433
    var artworkKey = ""
    var artworkName = ""

    static let kind = "MornyePlayer"
    /// Inside Echo, Mornye shares Echo's App Group; its widget files stay in
    /// a folder of their own so they never meet Echo's widget files.
    static var container: URL? {
        let group = Bundle.main.object(forInfoDictionaryKey: "PlayerWidgetAppGroup") as? String
            ?? "group.com.echomusic.app"
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return nil
        }
        let folder = root.appendingPathComponent("MornyePlayerWidget", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func read() -> PlayerWidgetState {
        guard let url = container?.appendingPathComponent("player.json"),
              let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return state
    }

    var artworkURL: URL? {
        guard !artworkName.isEmpty, !artworkName.contains("/") else { return nil }
        return Self.container?.appendingPathComponent(artworkName)
    }

    static var preview: PlayerWidgetState {
        var value = Self()
        value.title = "Your favorite music"
        value.artist = "Mornye"
        value.album = "Now Playing"
        value.canPlay = true
        value.canPrevious = true
        value.canNext = true
        return value
    }
}
