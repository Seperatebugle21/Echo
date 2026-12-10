import Foundation
import Observation

enum FetchQuality: Int, CaseIterable, Identifiable {
    case kbps128 = 128
    case kbps192 = 192
    case kbps320 = 320

    var id: Int {
        rawValue
    }

    var title: String {
        "\(rawValue) kbps"
    }
}

@Observable
final class FetchSettings {

    static let shared = FetchSettings()

    private static let qualityKey = "fetchAudioQuality"
    private static let bestArtworkKey = "fetchBestArtwork"
    private static let alwaysDefaultKey = "fetchAlwaysDefaultDownload"
    private static let defaultServiceKey = "fetchDefaultDownloadService"
    private static let defaultQualityKey = "fetchDefaultDownloadQuality"
    private static let defaultFormatKey = "fetchDefaultDownloadFormat"
    @ObservationIgnored private let defaults: UserDefaults

    var quality: FetchQuality {
        didSet { defaults.set(quality.rawValue, forKey: Self.qualityKey) }
    }

    var format: FetchFormat {
        didSet { defaults.set(format.rawValue, forKey: FetchFormat.defaultsKey) }
    }

    /// Look up the cover in Apple's catalog at full resolution and keep
    /// whichever of that and the source's cover is larger.
    var bestArtwork: Bool {
        didSet { defaults.set(bestArtwork, forKey: Self.bestArtworkKey) }
    }

    /// Download with the choice below instead of asking for a source and
    /// quality before every download. Off: Fetch asks every time.
    var alwaysDefault: Bool {
        didSet { defaults.set(alwaysDefault, forKey: Self.alwaysDefaultKey) }
    }

    /// The source, its quality and the format to save as, for `alwaysDefault`.
    /// Empty means the source's own default.
    var defaultService: String {
        didSet { defaults.set(defaultService, forKey: Self.defaultServiceKey) }
    }
    var defaultQuality: String {
        didSet { defaults.set(defaultQuality, forKey: Self.defaultQualityKey) }
    }
    var defaultFormat: FetchFormat {
        didSet { defaults.set(defaultFormat.rawValue, forKey: Self.defaultFormatKey) }
    }

    var embedArtwork = true
    var embedMetadata = true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        quality = FetchQuality(rawValue: defaults.integer(forKey: Self.qualityKey)) ?? .kbps320
        let storedFormat = FetchFormat.stored(in: defaults)
        format = storedFormat
        bestArtwork = defaults.bool(forKey: Self.bestArtworkKey)
        alwaysDefault = defaults.bool(forKey: Self.alwaysDefaultKey)
        defaultService = defaults.string(forKey: Self.defaultServiceKey) ?? ""
        defaultQuality = defaults.string(forKey: Self.defaultQualityKey) ?? ""
        defaultFormat = defaults.string(forKey: Self.defaultFormatKey).flatMap(FetchFormat.init(rawValue:)) ?? storedFormat
    }
}
