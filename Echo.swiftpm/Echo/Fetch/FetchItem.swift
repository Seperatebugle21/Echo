import Foundation
import Observation

enum FetchStatus: Equatable {

    case queued

    // Dit zijn OVERALL progresswaarden 0...1
    case preparing(Double)
    case downloading(Double)
    case processing(Double)

    case completed
    case failed(String)


    var progress: Double? {

        switch self {

        case .preparing(let value),
             .downloading(let value),
             .processing(let value):

            return min(
                max(value, 0),
                1
            )

        default:
            return nil
        }
    }


    var title: String {

        switch self {

        case .queued:
            return String(localized: "fetch_status_queued")

        case .preparing:
            return String(localized: "fetch_status_preparing")

        case .downloading:
            return String(localized: "fetch_status_downloading")

        case .processing:
            return String(localized: "fetch_status_encoding")

        case .completed:
            return String(localized: "fetch_status_completed")

        case .failed(let message):
            return message
        }
    }
}


enum FetchQueueState: Equatable { case pending, completed, failed }

/// Where a song sits in the queue; changes only on transitions, so lists that
/// sort on it are not redrawn for every progress tick.
enum FetchActivity: Equatable { case queued, active, completed, failed }

/// The album or playlist a song was downloaded with. Songs that share one
/// show as a single row in the downloads list.
struct FetchGroup: Hashable {
    enum Kind: String { case album, playlist }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String?
    let artworkURL: URL?

    init(id: String, kind: Kind, title: String, subtitle: String? = nil, artworkURL: URL? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle.flatMap { $0.isEmpty ? nil : $0 }
        self.artworkURL = artworkURL
    }

    static func == (lhs: FetchGroup, rhs: FetchGroup) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

@Observable
final class FetchItem: Identifiable {

    let id =
        UUID()

    let spotifyURL:
        URL

    var title:
        String

    var artist:
        String

    var album:
        String?

    var youtubeURL:
        URL?

    var permissionConfirmed =
        false

    var artworkURL:
        URL?

    /// Set when the song was picked in a repository source that has its audio.
    var sourceAudioURL: URL?
    var sourceAudioFormat: String?
    /// Request headers the source needs for its audio (kept in memory only).
    var sourceAudioHeaders: [String: String] = [:]
    /// A song from an installed extension: its audio is resolved again right
    /// before each download attempt, since such links are often temporary.
    var sourceExtensionID: String?
    /// Mornye's source waits until its verification is done.
    var waitsForVerification = false
    /// A song already in the library whose audio this download replaces;
    /// the song keeps its id, so its plays, favorites and playlists stay.
    var replacesSongID: UUID?
    var sourceTrackID: String?

    var destinationPlaylistPositions:
        [UUID: Int]

    var destinationAlbums: [LibraryAlbumDestination]

    /// The album or playlist this song was downloaded with, if any.
    var group: FetchGroup?

    /// A song found in Mornye: its track as Mornye knows it, which Mornye
    /// downloads before Fetch processes the file.
    var mornyeTrack: String?
    var mornyeKey: String?
    /// The song's id in Mornye's own queue while Mornye downloads it.
    var mornyeQueueID: String?
    /// The source and quality picked for Mornye's download; nil for Mornye's defaults.
    var mornyeService: String?
    var mornyeQuality: String?

    /// The format to save this song in, when it was picked for this download.
    var outputFormat: FetchFormat?
    /// Echo's own downloader (yt-dlp) was picked for this song, not a Mornye
    /// source, with this MP3 bitrate.
    var usesEchoDownloader = false
    var outputQuality: FetchQuality?
    /// Lyrics the source handed over with the file (Mornye), stored in the result.
    var embeddedLyrics: String?
    /// The album's animated cover the source handed over (Mornye), kept for the song.
    var motionArtworkURL: URL?
    var motionArtworkRatio: Double?

    /// When the song was added and when it finished, for sorting the list.
    let addedAt = Date()
    private(set) var finishedAt: Date?

    private(set) var activity: FetchActivity = .queued
    private(set) var queueState: FetchQueueState = .pending
    @ObservationIgnored private var retryBudget = FetchRetryBudget()
    var automaticRetryCount: Int { retryBudget.used }
    func consumeAutomaticRetry(after error: Error? = nil) -> Bool { retryBudget.consume(after: error) }
    func resetAutomaticRetries() { retryBudget = FetchRetryBudget() }

    /// Set by the app's diagnostics log; called on every status change.
    static var statusObserver: ((FetchItem, FetchStatus, FetchStatus) -> Void)?

    var status: FetchStatus = .queued {
        didSet {
            Self.statusObserver?(self, oldValue, status)
            let next: FetchQueueState
            switch status { case .completed: next = .completed; case .failed: next = .failed; default: next = .pending }
            if queueState != next { queueState = next }
            let phase: FetchActivity
            switch status {
            case .queued: phase = .queued
            case .completed: phase = .completed
            case .failed: phase = .failed
            default: phase = .active
            }
            if activity != phase {
                activity = phase
                finishedAt = phase == .completed || phase == .failed ? Date() : nil
            }
        }
    }


    init(
        spotifyURL: URL,
        title: String,
        artist: String,
        album: String? = nil,
        artworkURL: URL? = nil,
        youtubeURL: URL? = nil,
        permissionConfirmed: Bool = false,
        destinationPlaylistPositions: [UUID: Int] = [:],
        destinationAlbums: [LibraryAlbumDestination] = [],
        automaticRetryCount: Int = 0
    ) {

        self.retryBudget = FetchRetryBudget(used: automaticRetryCount)

        self.spotifyURL =
            spotifyURL

        self.title =
            title

        self.artist =
            artist

        self.album =
            album

        self.artworkURL =
            artworkURL

        self.youtubeURL =
            youtubeURL

        self.permissionConfirmed =
            permissionConfirmed

        self.destinationPlaylistPositions =
            destinationPlaylistPositions
        self.destinationAlbums = LibraryAlbumDestination.unique(destinationAlbums)
    }
}
