import Foundation

/// Wall-clock deadlines survive pauses and suspension; end-of-item targets one selection.
struct SleepTimerState: Equatable {
    private(set) var deadline: Date?
    private(set) var songID: UUID?
    /// When the running countdown started and how many minutes it was set to, for its progress ring.
    private(set) var startedAt: Date?
    private(set) var minutes: Int?
    var isActive: Bool { deadline != nil || songID != nil }

    mutating func start(minutes: Int, now: Date = Date()) {
        songID = nil
        let clamped = min(720, max(1, minutes))
        self.minutes = clamped
        startedAt = now
        deadline = now.addingTimeInterval(Double(clamped) * 60)
    }
    mutating func endOfItem(_ id: UUID) { deadline = nil; startedAt = nil; minutes = nil; songID = id }
    mutating func cancel() { deadline = nil; startedAt = nil; minutes = nil; songID = nil }
    /// The share of the countdown still left, from 1 at the start to 0 at the deadline.
    func remainingFraction(at now: Date = Date()) -> Double {
        guard let deadline, let startedAt else { return 0 }
        let total = deadline.timeIntervalSince(startedAt)
        guard total > 0 else { return 0 }
        return min(1, max(0, deadline.timeIntervalSince(now) / total))
    }
    func isExpired(at now: Date = Date()) -> Bool { deadline.map { now >= $0 } ?? false }
    mutating func selectionChanged(to id: UUID?) {
        if let songID, songID != id { cancel() }
    }
    mutating func consumeCompletion(of id: UUID?) -> Bool {
        guard let songID, songID == id else { return false }
        cancel()
        return true
    }
}
