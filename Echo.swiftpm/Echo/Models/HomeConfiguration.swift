import Foundation

/// Stable identifiers keep a saved Home order intact as new sections become available.
enum HomeSection: String, Codable, CaseIterable, Identifiable {
    case nowPlaying, quickAccess, quickPicks, forYou, recentlyPlayed, artists, recentlyAdded
    case discovery, albums, favorites, podcasts, onlineAlbums
    case hiddenGems, revisitAlbums, listeningWeek, vibe, surprise, flow, timeMachine, upNext
    case playlists, favoriteAlbums
    case recommended, rediscover, stations, topWeek

    var id: String { rawValue }
    var detailKey: String { "home_section_detail_" + rawValue }
    var titleKey: String {
        switch self {
        case .nowPlaying: "home_now_playing"
        case .quickAccess: "home_quick_access"
        case .quickPicks: "home_quick_picks"
        case .forYou: "home_for_you"
        case .recentlyPlayed: "homeview_recent_played"
        case .artists: "home_favorite_artists"
        case .recentlyAdded: "homeview_recent_added"
        case .discovery: "home_discovery_title"
        case .albums: "home_local_albums"
        case .favorites: "homeview_favorites"
        case .podcasts: "podcasts_recommended"
        case .onlineAlbums: "home_online_albums"
        case .hiddenGems: "smart_hidden_gems"
        case .revisitAlbums: "smart_revisit"
        case .listeningWeek: "smart_week"
        case .vibe: "smart_vibe"
        case .surprise: "smart_surprise"
        case .flow: "smart_flow"
        case .timeMachine: "smart_time_machine"
        case .upNext: "smart_up_next"
        case .playlists: "libraryview_playlists"
        case .favoriteAlbums: "library_favorite_albums"
        case .recommended: "home_recommended"
        case .rediscover: "home_rediscover"
        case .stations: "home_stations"
        case .topWeek: "home_top_week"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: "play.rectangle.fill"
        case .quickAccess: "square.grid.2x2.fill"
        case .quickPicks: "sparkles"
        case .forYou: "person.crop.square"
        case .recentlyPlayed: "clock"
        case .artists: "person.2.fill"
        case .recentlyAdded: "plus.circle"
        case .discovery: "safari"
        case .albums, .revisitAlbums, .onlineAlbums: "square.stack.fill"
        case .favorites, .favoriteAlbums: "heart.fill"
        case .podcasts: "dot.radiowaves.left.and.right"
        case .hiddenGems: "diamond.fill"
        case .listeningWeek: "chart.bar.fill"
        case .vibe: "sun.max.fill"
        case .surprise: "dice.fill"
        case .flow: "waveform"
        case .timeMachine: "clock.arrow.circlepath"
        case .upNext: "list.bullet"
        case .playlists: "music.note.list"
        case .recommended: "wand.and.stars"
        case .rediscover: "arrow.counterclockwise"
        case .stations: "antenna.radiowaves.left.and.right"
        case .topWeek: "chart.line.uptrend.xyaxis"
        }
    }
}

struct HomeConfiguration: Equatable {
    static let storageKey = "homeConfiguration.v1"
    static let minimumSections = 2
    static let defaults = Self(sections: [
        .nowPlaying, .quickAccess, .topWeek, .quickPicks, .recommended, .stations, .forYou, .recentlyPlayed, .artists, .recentlyAdded,
        .discovery, .albums, .favorites, .podcasts, .onlineAlbums, .hiddenGems, .rediscover, .revisitAlbums,
        .listeningWeek, .vibe, .surprise, .flow, .timeMachine, .upNext
    ])
    private(set) var sections: [HomeSection]

    static func decode(_ value: String) -> Self {
        guard let data = value.data(using: .utf8),
              let identifiers = try? JSONDecoder().decode([String].self, from: data) else { return defaults }
        var seen = Set<HomeSection>()
        let sections = identifiers.compactMap(HomeSection.init(rawValue:)).filter { seen.insert($0).inserted }
        guard sections.count >= minimumSections else { return defaults }
        return Self(sections: sections)
    }

    /// Sections added in an update show up once in a Home that was already
    /// arranged, next to the section they belong with. Removing them later sticks.
    static let introduced: [(section: HomeSection, after: HomeSection)] = [
        (.recommended, .quickPicks), (.stations, .recommended), (.rediscover, .hiddenGems), (.topWeek, .quickAccess)
    ]
    static let introducedKey = "homeConfiguration.introduced"

    static func migrated(_ stored: String, defaults: UserDefaults = .standard) -> String? {
        var offered = Set(defaults.stringArray(forKey: introducedKey) ?? [])
        let pending = introduced.filter { !offered.contains($0.section.rawValue) }
        guard !pending.isEmpty else { return nil }
        offered.formUnion(pending.map(\.section.rawValue))
        defaults.set(Array(offered).sorted(), forKey: introducedKey)
        guard !stored.isEmpty else { return nil }
        var configuration = decode(stored)
        for entry in pending where !configuration.sections.contains(entry.section) {
            var sections = configuration.sections
            let index = sections.firstIndex(of: entry.after).map { $0 + 1 } ?? min(3, sections.count)
            sections.insert(entry.section, at: index)
            configuration.sections = sections
        }
        return configuration.encoded
    }

    var encoded: String {
        guard let data = try? JSONEncoder().encode(sections.map(\.rawValue)) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    mutating func add(_ section: HomeSection) {
        guard !sections.contains(section) else { return }
        sections.append(section)
    }

    mutating func remove(_ section: HomeSection) {
        guard sections.count > Self.minimumSections else { return }
        sections.removeAll { $0 == section }
    }

    mutating func reorder(_ sections: [HomeSection]) {
        guard sections.count == self.sections.count, Set(sections) == Set(self.sections) else { return }
        self.sections = sections
    }
}

/// The chips at the top of Home: everything, or only one kind of section.
enum HomeFilter: String, CaseIterable, Identifiable {
    case all, mixes, music, podcasts

    static let storageKey = "home.filter"
    var id: String { rawValue }
    var titleKey: String { "home_filter_" + rawValue }

    func includes(_ section: HomeSection) -> Bool {
        switch section {
        // What plays and the shortcuts are always there.
        case .nowPlaying, .quickAccess: return true
        default: break
        }
        switch self {
        case .all: return true
        case .podcasts: return section == .podcasts
        case .mixes:
            return [.forYou, .recommended, .stations, .rediscover, .vibe, .surprise, .flow, .hiddenGems, .quickPicks].contains(section)
        case .music:
            return section != .podcasts
        }
    }
}
