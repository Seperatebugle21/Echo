import Foundation
import Observation
import UserNotifications
import BackgroundTasks
import UIKit
import CryptoKit

extension Notification.Name { static let echoOpenPodcast = Notification.Name("EchoOpenPodcast") }

@MainActor @Observable final class PodcastNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = PodcastNotifications()
    private(set) var follows: [Int: PodcastFollow] = [:]
    private(set) var busy: Set<Int> = []
    var errorKey: String?
    var permissionDenied = false
    /// Set after following a show while iOS Background App Refresh is off for Echo.
    var backgroundRefreshOff = false
    /// When iOS last woke Echo to check feeds while the app was closed.
    var lastBackgroundCheck: Date? { UserDefaults.standard.object(forKey: Self.lastBackgroundCheckKey) as? Date }
    static let lastBackgroundCheckKey = "podcastLastBackgroundCheck"
    /// How often Echo asks iOS to wake it. iOS decides the exact moment; it never wakes apps earlier
    /// and may wait longer when the phone is in Low Power Mode or Echo is rarely used.
    static let refreshInterval: TimeInterval = 15 * 60
    static let processingInterval: TimeInterval = 60 * 60
    /// Even with nothing scheduled in between, a show is never left unchecked longer than this
    /// when Echo gets background time (for example while music plays).
    static let maximumAge: TimeInterval = 6 * 3600
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var ingesting: Set<Int> = []
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    private var stateURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Podcasts/notifications.json")
    }
    override init() {
        super.init()
        if let data = try? Data(contentsOf: stateURL), let saved = try? JSONDecoder().decode([Int: PodcastFollow].self, from: data) { follows = saved }
        center.delegate = self
    }
    /// No server is involved: iOS wakes Echo now and then (app refresh, and processing time while
    /// charging), and Echo checks the followed feeds itself. While Echo plays in the background it
    /// also checks every 20 minutes. iOS decides the exact timing and skips apps swiped away.
    func registerBackgroundTask() {
        let kinds: [(BackgroundKind, Double)] = [(.refresh, 25), (.processing, 120)]
        for (kind, budget) in kinds {
            for identifier in Self.candidates(kind) {
                if register(identifier, budget: budget) { registered[kind, default: []].append(identifier) }
            }
        }
        schedule()
        checkWhileRunningInBackground()
    }

    /// App refresh (about 30 seconds), and processing: longer runs iOS usually grants while charging.
    enum BackgroundKind: String { case refresh = "podcast-refresh", processing = "podcast-processing" }
    @ObservationIgnored private var registered: [BackgroundKind: [String]] = [:]
    /// Per kind: the identifier iOS accepted, or why every form was refused.
    @ObservationIgnored private var scheduleResult: [BackgroundKind: String] = [:]

    /// SideStore installs Echo under a changed bundle ID (a team ID is added) and may rewrite the
    /// identifiers in Info.plist, so iOS can refuse the plain name ("Unrecognized Identifier").
    /// Try every form that Info.plist permits: its own entries, then the actual bundle ID as prefix.
    static func candidates(_ kind: BackgroundKind) -> [String] {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []
        var list = permitted.filter { !$0.hasSuffix(".*") && $0.hasSuffix("." + kind.rawValue) }
        if let bundle = Bundle.main.bundleIdentifier, !bundle.isEmpty { list.append("\(bundle).\(kind.rawValue)") }
        list.append("com.echomusic.app.\(kind.rawValue)")
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted && isPermitted($0, in: permitted) }
    }

    /// A trailing ".*" entry permits any identifier with that prefix.
    static func isPermitted(_ identifier: String, in permitted: [String]) -> Bool {
        permitted.contains { entry in
            entry.hasSuffix(".*") ? identifier.hasPrefix(String(entry.dropLast())) && identifier.count > entry.count - 1
                                  : entry == identifier
        }
    }

    private func register(_ identifier: String, budget: Double) -> Bool {
        // iOS can stop the app with an uncatchable exception for an identifier it does not accept.
        // If that happened before, skip this form instead of crashing at every launch.
        let guardKey = "podcast.backgroundTask.registering.\(identifier)"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: guardKey) else { return false }
        defaults.set(true, forKey: guardKey)
        defaults.synchronize()
        let accepted = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            Task { @MainActor in self.run(task, budget: budget) }
        }
        defaults.set(false, forKey: guardKey)
        return accepted
    }

    private func run(_ task: BGTask, budget: Double) {
        Task { @MainActor in
            // Ask for the next wake-up first, so a run that iOS cuts short still leaves one.
            self.schedule()
            let work = Task {
                await self.refresh(force: true)
                // Friends' inbox (Echo Online) is checked on the same wake-up.
                await EchoOnline.shared.backgroundCheck()
            }
            // App refresh gets about 30 seconds; finish cleanly before iOS stops the app.
            let deadline = Task { try await Task.sleep(for: .seconds(budget)); work.cancel() }
            task.expirationHandler = { work.cancel() }
            await work.value
            deadline.cancel()
            if !work.isCancelled { UserDefaults.standard.set(Date(), forKey: Self.lastBackgroundCheckKey) }
            task.setTaskCompleted(success: !work.isCancelled)
            self.schedule()
        }
    }

    func schedule() {
        guard !follows.isEmpty || EchoOnline.shared.isSignedIn else {
            for identifier in registered.values.joined() { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
            return
        }
        // Submitting again replaces the pending request with the same identifier.
        submit(.refresh) { identifier in
            let request = BGAppRefreshTaskRequest(identifier: identifier)
            request.earliestBeginDate = Date().addingTimeInterval(Self.refreshInterval)
            return request
        }
        submit(.processing) { identifier in
            let request = BGProcessingTaskRequest(identifier: identifier)
            request.requiresNetworkConnectivity = true
            request.earliestBeginDate = Date().addingTimeInterval(Self.processingInterval)
            return request
        }
    }

    private func submit(_ kind: BackgroundKind, _ make: (String) -> BGTaskRequest) {
        let identifiers = registered[kind] ?? []
        guard !identifiers.isEmpty else {
            scheduleResult[kind] = "not registered (\(Self.candidates(kind).joined(separator: ", ")))"
            return
        }
        var problems: [String] = []
        for identifier in identifiers {
            do {
                try BGTaskScheduler.shared.submit(make(identifier))
                scheduleResult[kind] = "OK as \(identifier)"
                // Only one form may be pending, or iOS would wake Echo twice for the same check.
                for other in identifiers where other != identifier { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: other) }
                return
            } catch {
                let code = (error as NSError).code
                problems.append("\(identifier): code \(code)")
            }
        }
        scheduleResult[kind] = "refused: " + problems.joined(separator: "; ")
    }

    /// Shown in Developer settings, to see why iOS would never wake Echo.
    var backgroundStatus: String {
        let refresh: String
        switch UIApplication.shared.backgroundRefreshStatus {
        case .available: refresh = ProcessInfo.processInfo.isLowPowerModeEnabled ? "Low Power Mode" : "On"
        case .denied: refresh = "Background App Refresh off"
        case .restricted: refresh = "Restricted"
        @unknown default: refresh = "Unknown"
        }
        let last = lastBackgroundCheck.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "never"
        let bundle = Bundle.main.bundleIdentifier ?? "?"
        return "\(follows.count) followed · \(refresh) · last background check: \(last) · bundle \(bundle)"
            + " · refresh: \(scheduleResult[.refresh] ?? "-") · processing: \(scheduleResult[.processing] ?? "-")"
    }
    /// Background audio keeps Echo running; use that time instead of waiting for iOS to wake it.
    private func checkWhileRunningInBackground() {
        Task { @MainActor in
            while true {
                do { try await Task.sleep(for: .seconds(20 * 60)) } catch { return }
                if UIApplication.shared.applicationState == .background { await refresh() }
                else if follows.values.contains(where: { Date().timeIntervalSince($0.lastChecked) >= Self.maximumAge }) { await refresh() }
            }
        }
    }
    func toggle(_ show: PodcastShow) async {
        guard !busy.contains(show.id) else { return }
        if follows[show.id] != nil {
            follows.removeValue(forKey: show.id)
            persist()
            center.removePendingNotificationRequests(withIdentifiers: [requestID(show.id)])
            center.removeDeliveredNotifications(withIdentifiers: [requestID(show.id)])
            schedule()
            return
        }
        busy.insert(show.id)
        defer { busy.remove(show.id) }
        do {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .denied { permissionDenied = true; return }
            if settings.authorizationStatus == .notDetermined {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { permissionDenied = true; return }
            }
            let feed = try await PodcastCatalog.shared.feed(for: show)
            try Task.checkCancellation()
            let now = Date()
            follows[show.id] = PodcastFollow(show: show, enabledAt: now,
                knownIDs: Set(feed.episodes.filter { ($0.published ?? now) <= now }.map(\.id)), lastChecked: now)
            persist()
            schedule()
            // Without Background App Refresh iOS never wakes Echo, so new episodes only show up when it opens.
            if UIApplication.shared.backgroundRefreshStatus != .available { backgroundRefreshOff = true }
        } catch { if !Task.isCancelled { errorKey = "podcast_notifications_error" } }
    }
    func refresh(force: Bool = false) async {
        // When iOS wakes Echo for a background check, the launch check may already be running.
        // Wait for it instead of returning at once: reporting the background task as finished
        // early lets iOS suspend Echo before the feeds are checked and the notification is sent.
        while refreshing {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        guard !follows.isEmpty else { return }
        refreshing = true
        defer { refreshing = false; schedule() }
        let permission = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(permission.authorizationStatus) else { return }
        // Background runs check everything not checked in the last few minutes.
        let minimumAge: TimeInterval = force ? 5 * 60 : 3600
        let due = Array(follows.values).sorted(by: { $0.lastChecked < $1.lastChecked }).filter {
            !busy.contains($0.show.id) && Date().timeIntervalSince($0.lastChecked) >= minimumAge
        }
        busy.formUnion(due.map(\.show.id))
        defer { busy.subtract(due.map(\.show.id)) }
        // Fetch feeds side by side so many follows fit in iOS's short background window.
        await withTaskGroup(of: (PodcastShow, PodcastFeed?).self) { group in
            var waiting = due.makeIterator()
            for _ in 0..<6 { // at most six requests at once
                guard let follow = waiting.next() else { break }
                group.addTask { (follow.show, try? await PodcastCatalog.shared.feed(for: follow.show)) }
            }
            while let result = await group.next() {
                if let follow = waiting.next() {
                    group.addTask { (follow.show, try? await PodcastCatalog.shared.feed(for: follow.show)) }
                }
                // A failed feed keeps its baseline and is retried on the next refresh.
                guard let feed = result.1, !Task.isCancelled else { continue }
                try? await ingest(feed.episodes, show: result.0)
            }
        }
    }
    func ingest(_ episodes: [PodcastEpisode], show: PodcastShow) async throws {
        guard !ingesting.contains(show.id), var follow = follows[show.id] else { return }
        ingesting.insert(show.id)
        defer { ingesting.remove(show.id) }
        let now = Date(), fresh = PodcastReleaseDetection.fresh(episodes, follow: follow, now: Date())
        if let newest = fresh.first {
            let content = UNMutableNotificationContent()
            let locale = EchoLanguage.current.locale
            content.title = String(localized: "podcast_notification_title", locale: locale)
            let format = String(localized: fresh.count > 1 ? "podcast_notification_multiple" : "podcast_notification_body", locale: locale)
            content.body = fresh.count > 1 ? String(format: format, show.title, newest.title, fresh.count) : String(format: format, show.title, newest.title)
            content.sound = .default
            content.threadIdentifier = "podcast-\(show.id)"
            content.userInfo = ["echoPodcastShow": try JSONEncoder().encode(show).base64EncodedString()]
            try Task.checkCancellation()
            try await center.add(UNNotificationRequest(identifier: requestID(show.id), content: content, trigger: nil))
        }
        guard follows[show.id] != nil else { return }
        follow.knownIDs = PodcastReleaseDetection.knownIDs(after: episodes, follow: follow, now: now)
        follow.lastChecked = now
        follows[show.id] = follow
        persist()
    }
    private func requestID(_ id: Int) -> String { "echo.podcast.\(id)" }
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(follows).write(to: stateURL, options: .atomic)
        } catch { errorKey = "podcasts_storage_error" }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let encoded = response.notification.request.content.userInfo["echoPodcastShow"] as? String
        let inbox = response.notification.request.content.userInfo["echoOnlineInbox"] != nil
        Task { @MainActor in
            if inbox {
                EchoOnline.shared.openInbox = true
                AppRouter.shared.open(.tab(.social))
            }
            if let encoded, let data = Data(base64Encoded: encoded), let show = try? JSONDecoder().decode(PodcastShow.self, from: data) {
                AppRouter.shared.open(.podcast(show))
            }
            completionHandler()
        }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
