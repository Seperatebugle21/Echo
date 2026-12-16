import Foundation
import os

/// Lightweight measurements for Instruments and debug builds.
///
/// Signpost intervals ("Points of Interest" in Instruments) cost next to nothing
/// while Instruments is not recording, so they stay in release builds. Counters
/// and timing logs exist in debug builds only.
enum EchoPerformance {
    static let signposter = OSSignposter(subsystem: "com.echomusic.app", category: .pointsOfInterest)

    /// Measures `work` as a named interval in Instruments; debug builds also log its duration.
    @inline(__always)
    static func measure<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        #if DEBUG
        let start = DispatchTime.now().uptimeNanoseconds
        #endif
        defer {
            signposter.endInterval(name, state)
            #if DEBUG
            let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            let label = String(describing: name)
            logger.debug("\(label, privacy: .public): \(milliseconds, format: .fixed(precision: 1)) ms")
            #endif
        }
        return try work()
    }

    /// An interval started with `begin`, for work that does not fit in a closure.
    struct Interval {
        fileprivate let name: StaticString
        fileprivate let state: OSSignpostIntervalState
    }

    static func begin(_ name: StaticString) -> Interval {
        Interval(name: name, state: signposter.beginInterval(name, id: signposter.makeSignpostID()))
    }

    static func end(_ interval: Interval) {
        signposter.endInterval(interval.name, interval.state)
    }

    // MARK: Artwork

    static func beginArtworkDecode() -> Interval {
        begin("Artwork decode")
    }

    static func endArtworkDecode(_ interval: Interval) {
        end(interval)
        #if DEBUG
        counters.withLock { $0.decodes += 1 }
        #endif
    }

    @inline(__always)
    static func countArtworkLookup(hit: Bool) {
        #if DEBUG
        let misses = counters.withLock { value -> Int in
            if hit { value.hits += 1 } else { value.misses += 1 }
            return value.misses
        }
        if !hit, misses % 500 == 0 { logArtworkStatistics(reason: "every 500 misses") }
        #endif
    }

    /// A decode that was skipped because no view waited for it any more.
    static func countArtworkSkipped() {
        #if DEBUG
        counters.withLock { $0.skipped += 1 }
        #endif
    }

    static func logArtworkStatistics(reason: String) {
        #if DEBUG
        let value = counters.withLock { $0 }
        let lookups = max(1, value.hits + value.misses)
        logger.debug("""
            Artwork (\(reason, privacy: .public)): \(value.hits) hits, \(value.misses) misses \
            (\(value.hits * 100 / lookups)% hit rate), \(value.decodes) decoded, \(value.skipped) skipped
            """)
        #endif
    }

    #if DEBUG
    private struct ArtworkCounters {
        var hits = 0, misses = 0, decodes = 0, skipped = 0
    }

    private static let counters = OSAllocatedUnfairLock(initialState: ArtworkCounters())
    private static let logger = Logger(subsystem: "com.echomusic.app", category: "Performance")
    #endif
}
