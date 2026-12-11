import Foundation

enum ListeningEndReason: String, Codable, Sendable { case completed, skipped, selected, failed }

struct ListeningSegment: Codable, Sendable {
    let start: Date
    let end: Date
    let seconds: Double
}

struct ListeningEvent: Identifiable, Codable, Sendable {
    let id: UUID
    let songID: UUID
    let title: String
    let artist: String
    let startedAt: Date
    var segments: [ListeningSegment] = []
    var reason: ListeningEndReason?
    var seconds: Double { segments.reduce(0) { $0 + $1.seconds } }
}

/// Counts audible advancement, never a seek destination or time spent paused/buffering.
struct ListeningAccumulator {
    private(set) var event: ListeningEvent?
    private var anchor: (date: Date, position: Double)?
    private var pending: ListeningSegment?
    var audibleSeconds: Double { (event?.seconds ?? 0) + (pending?.seconds ?? 0) }

    mutating func begin(song: Song, at date: Date, position: Double = 0) {
        event = ListeningEvent(id: UUID(), songID: song.id, title: song.title, artist: song.artist, startedAt: date)
        anchor = (date, position); pending = nil
    }
    mutating func sample(at date: Date, position: Double, playing: Bool) {
        defer { anchor = (date, position) }
        guard position.isFinite, let old = anchor, playing, event != nil else { return }
        let elapsed = date.timeIntervalSince(old.date)
        let advancement = position - old.position
        guard elapsed > 0, advancement > 0 else { return }
        // Ignore discontinuities (seeks). A small tolerance accommodates audio snapshot jitter.
        guard advancement <= elapsed * 2 + 0.5 else { checkpoint(); return }
        let seconds = min(elapsed, advancement)
        if let previous = pending {
            pending = ListeningSegment(start: previous.start, end: date, seconds: previous.seconds + seconds)
        } else { pending = ListeningSegment(start: old.date, end: date, seconds: seconds) }
    }
    mutating func reanchor(at date: Date, position: Double) { checkpoint(); anchor = (date, position) }
    mutating func checkpoint() {
        if let pending { event?.segments.append(pending) }
        pending = nil
    }
    mutating func finish(_ reason: ListeningEndReason) -> ListeningEvent? {
        checkpoint(); event?.reason = reason
        defer { event = nil; anchor = nil }
        return event
    }
}

/// The length of a period in the listening overview.
enum ListeningPeriodKind: String, CaseIterable, Identifiable, Sendable {
    case week, month, year
    var id: String { rawValue }
    var component: Calendar.Component {
        switch self { case .week: .weekOfYear; case .month: .month; case .year: .year }
    }
    /// How the chart splits the period: days for a week or month, months for a year.
    var bucket: Calendar.Component { self == .year ? .month : .day }

    func interval(offset: Int, from now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        let date = calendar.date(byAdding: component, value: -offset, to: now) ?? now
        return calendar.dateInterval(of: component, for: date) ?? DateInterval(start: date, duration: 7 * 86400)
    }
}

/// Listening totals for one period (a week, month or year). Named after its first use.
struct ListeningWeek: Sendable {
    struct RankedSong: Identifiable, Sendable { var id: UUID; var title: String; var artist: String; var seconds: Double; var plays: Int = 0 }
    struct RankedArtist: Identifiable, Sendable { var id: String; var name: String; var seconds: Double; var plays: Int = 0 }
    struct Day: Identifiable, Sendable { var id: Date; var seconds: Double }
    let interval: DateInterval
    var seconds: Double = 0
    var plays: Int = 0
    var artists: Int = 0
    /// Different songs played in the period.
    var songs: Int = 0
    /// Days with any listening.
    var activeDays: Int = 0
    var skips: Int = 0
    var topSongs: [RankedSong] = []
    var topArtists: [RankedArtist] = []
    /// One entry per chart bar: days, or months for a year.
    var days: [Day] = []

    static func calculate(events: [ListeningEvent], containing date: Date, calendar: Calendar = .current) -> Self {
        let interval = calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: date, duration: 7 * 86400)
        return calculate(events: events, interval: interval, calendar: calendar)
    }

    static func calculate(events: [ListeningEvent], interval: DateInterval, bucket: Calendar.Component = .day,
                          topLimit: Int = 5, calendar: Calendar = .current) -> Self {
        var result = Self(interval: interval)
        var songs: [UUID: RankedSong] = [:], artistTotals: [String: RankedArtist] = [:], daily: [Date: Double] = [:]
        var active: Set<Date> = []
        func bucketInterval(_ date: Date) -> DateInterval {
            calendar.dateInterval(of: bucket, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86400)
        }
        for event in events where event.seconds > 0 {
            // Skip events that cannot touch the period without walking their segments.
            guard let last = event.segments.last, last.end > interval.start, event.startedAt < interval.end else { continue }
            var contribution = 0.0
            for segment in event.segments where segment.seconds > 0 && segment.end > segment.start {
                var cursor = max(segment.start, interval.start)
                let end = min(segment.end, interval.end)
                while cursor < end {
                    let slot = bucketInterval(cursor)
                    let boundary = min(end, slot.end)
                    guard boundary > cursor else { break }
                    let value = segment.seconds * boundary.timeIntervalSince(cursor) / segment.end.timeIntervalSince(segment.start)
                    daily[slot.start, default: 0] += value; contribution += value
                    active.insert(calendar.startOfDay(for: cursor))
                    cursor = boundary
                }
            }
            guard contribution > 0 else { continue }
            let startsInside = interval.start <= event.startedAt && event.startedAt < interval.end
            if startsInside { result.plays += 1; if event.reason == .skipped { result.skips += 1 } }
            result.seconds += contribution
            songs[event.songID, default: RankedSong(id: event.songID, title: event.title, artist: event.artist, seconds: 0)].seconds += contribution
            if startsInside { songs[event.songID]?.plays += 1 }
            let key = SmartMusicSelection.artistKey(event.artist)
            if !key.isEmpty {
                artistTotals[key, default: RankedArtist(id: key, name: event.artist, seconds: 0)].seconds += contribution
                if startsInside { artistTotals[key]?.plays += 1 }
            }
        }
        result.artists = artistTotals.count
        result.songs = songs.count
        result.activeDays = active.count
        result.topSongs = Array(songs.values.sorted { $0.seconds == $1.seconds ? $0.id.uuidString < $1.id.uuidString : $0.seconds > $1.seconds }.prefix(topLimit))
        result.topArtists = Array(artistTotals.values.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }.prefix(topLimit))
        var day = interval.start
        while day < interval.end {
            result.days.append(Day(id: day, seconds: daily[bucketInterval(day).start, default: 0]))
            guard let next = calendar.date(byAdding: bucket, value: 1, to: day), next > day else { break }; day = next
        }
        return result
    }
}

struct HistoricalMusicPeriod: Identifiable, Sendable {
    let monthsAgo: Int
    let songIDs: [UUID]
    var id: Int { monthsAgo }
    static func available(daily: [UUID: [String: Int]], songIDs: Set<UUID>, now: Date = Date(), calendar: Calendar = .current) -> [Self] {
        [1, 3, 6, 12].compactMap { months in
            guard let date = calendar.date(byAdding: .month, value: -months, to: now),
                  let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
            let first = SmartListeningSnapshot.dayKey(interval.start, calendar: calendar), last = SmartListeningSnapshot.dayKey(interval.end, calendar: calendar)
            let ranked = daily.compactMap { id, days -> (UUID, Int)? in
                guard songIDs.contains(id) else { return nil }
                let count = days.filter { $0.key >= first && $0.key < last }.values.reduce(0, +)
                return count > 0 ? (id, count) : nil
            }.sorted { $0.1 == $1.1 ? $0.0.uuidString < $1.0.uuidString : $0.1 > $1.1 }
            return ranked.isEmpty ? nil : Self(monthsAgo: months, songIDs: ranked.map(\.0))
        }
    }
}
