import Foundation
import Observation
import SwiftUI

/// Estimates how long the remaining downloads take, from how long recent songs took on this device.
@MainActor @Observable final class FetchTimeEstimate {
    static let shared = FetchTimeEstimate()

    private static let storageKey = "fetch.recentItemDurations"
    private static let fallbackSeconds: TimeInterval = 45
    private static let sampleLimit = 20

    @ObservationIgnored private var startedAt: [UUID: Date] = [:]
    private var recent: [TimeInterval]

    private init() {
        recent = (UserDefaults.standard.array(forKey: Self.storageKey) as? [Double]) ?? []
    }

    func started(_ id: UUID, at date: Date) { startedAt[id] = date }

    func ended(_ id: UUID, success: Bool) {
        guard let start = startedAt.removeValue(forKey: id), success else { return }
        let duration = Date().timeIntervalSince(start)
        // Ignore outliers such as a song that waited on a lost connection.
        guard duration > 1, duration < 30 * 60 else { return }
        recent = Array((recent + [duration]).suffix(Self.sampleLimit))
        UserDefaults.standard.set(recent, forKey: Self.storageKey)
    }

    /// Typical time for one song: the median of recent songs, which is robust to one slow download.
    var typicalSeconds: TimeInterval {
        guard !recent.isEmpty else { return Self.fallbackSeconds }
        let sorted = recent.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Seconds until every queued and active song is done, or nil when nothing is pending.
    /// With `only`, until those songs are done (an album, for example).
    func remaining(for items: [FetchItem], only: Set<UUID>? = nil, now: Date = Date()) -> TimeInterval? {
        let finish = schedule(for: items, now: now)
        let times = only.map { ids in finish.filter { ids.contains($0.key) }.map(\.value) } ?? Array(finish.values)
        return times.max()
    }

    /// When each pending song is expected to finish, in seconds from now.
    ///
    /// Fetch downloads `FetchManager.parallelDownloads` songs at the same
    /// time, so songs are laid out over that many lanes: the songs in
    /// progress first (with what is left of them), then every queued song in
    /// queue order on the lane that frees up first. A recorded duration is
    /// already how long one song takes while the others run alongside it.
    func schedule(for items: [FetchItem], now: Date = Date()) -> [UUID: TimeInterval] {
        let typical = typicalSeconds
        let laneCount = FetchManager.parallelDownloads
        var lanes: [TimeInterval] = []
        var finish: [UUID: TimeInterval] = [:]
        var queued: [FetchItem] = []

        for item in items where item.queueState == .pending {
            guard item.activity == .active else { queued.append(item); continue }
            let progress = item.status.progress ?? 0
            let elapsed = startedAt[item.id].map { now.timeIntervalSince($0) } ?? 0
            let left = max(typical - elapsed, typical * (1 - progress) * 0.5, 3)
            lanes.append(left)
            finish[item.id] = left
        }
        if lanes.count < laneCount { lanes += Array(repeating: 0, count: laneCount - lanes.count) }

        for item in queued {
            guard let lane = lanes.indices.min(by: { lanes[$0] < lanes[$1] }) else { break }
            lanes[lane] += typical
            finish[item.id] = lanes[lane]
        }
        return finish
    }

    /// "About 4 min left", rounded up to whole minutes so the label does not flicker every second.
    static func text(for seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return EchoLocalization.string("fetch_eta_under_minute") }
        let minutes = Int((seconds / 60).rounded(.up))
        let duration = Duration.seconds(minutes * 60)
        let units: Set<Duration.UnitsFormatStyle.Unit> = minutes >= 60 ? [.hours, .minutes] : [.minutes]
        let formatted = duration.formatted(
            .units(allowed: units, width: .abbreviated)
                .locale(EchoLanguage.current.locale)
        )
        return String(format: EchoLocalization.string("fetch_eta"), formatted)
    }
}

/// A small clock with the estimated time left; hidden when nothing is downloading.
struct FetchTimeRemainingLabel: View {
    let items: [FetchItem]
    /// Only these songs, such as one album; nil for the whole queue.
    var only: Set<UUID>? = nil
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { context in
            if let seconds = FetchTimeEstimate.shared.remaining(for: items, only: only, now: context.date) {
                Label(FetchTimeEstimate.text(for: seconds), systemImage: "clock")
                    .font(font)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
            }
        }
    }
}
