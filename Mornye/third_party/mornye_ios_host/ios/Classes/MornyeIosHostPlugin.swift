import AuthenticationServices
import Flutter
import UIKit
import UniformTypeIdentifiers

/// Notifications that connect Echo to the Mornye engine it hosts. Echo and
/// this plugin live in different modules, so they talk by name only.
enum MornyeHostNotification {
    /// Echo → Mornye: a URL Echo received (mornye://, Discord, audio files).
    /// userInfo["url"]: URL. userInfo["reply"]: ((Bool) -> Void)? receives whether Mornye handled it.
    static let openURL = Notification.Name("MornyeHostOpenURL")
    /// Echo → Mornye: a playback command ("play", "pause", "toggle",
    /// "previous", "next", "open", "stop"). userInfo["command"]: String,
    /// userInfo["reply"]: ((Bool) -> Void)? receives whether Mornye handled it.
    static let playerCommand = Notification.Name("MornyeHostPlayerCommand")
    /// Mornye → Echo: show the Mornye screen (the widget's mornye://player).
    static let present = Notification.Name("MornyeHostPresent")
    /// Mornye → Echo: Mornye's player started or stopped playing.
    /// userInfo["playing"]: Bool.
    static let playback = Notification.Name("MornyeHostPlayback")
    /// Mornye → Echo: show a verification/OAuth page in Echo's own browser,
    /// so its mornye:// callback stays inside Echo instead of iOS handing it
    /// to another app that registered the scheme. userInfo["url"]: URL,
    /// userInfo["callbackScheme"]: String, userInfo["reply"]: (Bool) -> Void
    /// receives whether Echo shows the page. Echo hands the callback back
    /// through `openURL`. Without an answer the system web auth session runs.
    static let openVerificationPage = Notification.Name("MornyeHostOpenVerificationPage")
    /// Mornye → Echo, posted on the main thread when iOS ends the short
    /// background grace period of Mornye's downloads. userInfo["reply"]:
    /// (Bool) -> Void, answered synchronously with whether Echo keeps the app
    /// running (iOS granted Echo a continued-processing task, or Echo plays
    /// audio). Then the downloads go on instead of being cancelled and paused
    /// until Echo returns to the foreground.
    static let backgroundExpiring = Notification.Name("MornyeHostBackgroundExpiring")
}

/// Whether a request was answered, shared by the reply and its timeout.
@MainActor
private final class MornyeHostOnce {
    var done = false
}

/// Mornye's iOS app delegate, as a plugin: when Mornye runs inside Echo there
/// is no FlutterAppDelegate, so the channels it set up are registered here on
/// the engine Echo creates. Main-actor isolated, like the app delegate it was.
@MainActor
public final class MornyeIosHostPlugin: NSObject, @preconcurrency FlutterPlugin {
    private let CHANNEL = "com.zarz.mornye/backend"
    private let DOWNLOAD_PROGRESS_STREAM_CHANNEL = "com.zarz.mornye/download_progress_stream"
    private let LIBRARY_SCAN_PROGRESS_STREAM_CHANNEL = "com.zarz.mornye/library_scan_progress_stream"
    private let LARGE_JSON_RESULT_FILE_KEY = "__json_file"
    private let LARGE_JSON_RESULT_FILE_THRESHOLD_BYTES = 256 * 1024
    private let streamQueue = DispatchQueue(label: "com.zarz.mornye.progress_stream", qos: .utility)
    private lazy var downloadProgressSubscription = DownloadProgressSubscription(connect: { [weak self] in
        guard let self else { throw NSError(domain: "CoreBackend", code: 1) }
        return try self.coreBackend.openDownloadProgress()
    })
    private var libraryScanProgressTimer: DispatchSourceTimer?
    private var libraryScanProgressEventSink: FlutterEventSink?
    private var lastLibraryScanProgressPayload: String?
    private var libraryScanProgressGeneration: UInt64 = 0
    private var backendChannel: FlutterMethodChannel?
    private var concertCalendar: ConcertCalendarBridge?
    private var playbackNotification: PlaybackNotificationBridge?
    private var linkNowPlaying: LinkNowPlayingBridge?
    private var audioRouteInfo: AudioRouteInfoBridge?
    private var spatialAudio: SpatialAudioBridge?
    private var musicHaptics: MusicHapticsBridge?
    private var audioOutput: AudioOutputBridge?
    private var castOutput: CastOutputPlugin?
    private var linkHost: LinkHostPlugin?
    private let coreBackend: CoreBackend = createCoreBackend()
    private var pendingSessionGrantEvents: [[String: Any]] = []
    private var observers: [NSObjectProtocol] = []

    private let securityScopedAccessLock = NSLock()
    private var securityScopedAccesses: [String: (URL, CoreDirectoryScope)] = [:]

    private var pendingDirectoryPickerResult: FlutterResult?
    private var audioOpenChannel: FlutterMethodChannel?
    private var pendingAudio: [[String]] = []
    private var audioOpenReady = false
    private let audioOpenQueue = DispatchQueue(label: "com.zarz.mornye.open_audio", qos: .userInitiated)

    /// Whether a download queue is active; while true a background assertion
    /// is acquired before work starts and renewed on later background entries.
    /// Main-thread only.
    private var downloadsActive = false
    private var downloadBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// Library scans and similar user-started work, by kind. Separate from
    /// downloads so ending one never drops the other's assertion.
    private var backgroundWorkTasks: [String: UIBackgroundTaskIdentifier] = [:]

    /// Strong reference to the in-flight ASWebAuthenticationSession; the
    /// session is deallocated (and its sheet dismissed) without it.
    private var activeWebAuthSession: ASWebAuthenticationSession?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = MornyeIosHostPlugin()
        // The registrar keeps the instance alive for the engine's lifetime.
        registrar.publish(instance)
        instance.configure(registrar.messenger())
    }

    private func configure(_ messenger: FlutterBinaryMessenger) {
        let audioChannel = FlutterMethodChannel(name: "com.zarz.mornye/open_audio", binaryMessenger: messenger)
        audioOpenChannel = audioChannel
        audioChannel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            guard call.method == "takePending" else { result(FlutterMethodNotImplemented); return }
            self.audioOpenReady = true
            result(self.pendingAudio)
            self.pendingAudio.removeAll()
        }
        concertCalendar = ConcertCalendarBridge(messenger: messenger) { [weak self] in
            self?.topViewController
        }
        PlayerWidgetBridge.shared.attach(messenger)
        let channel = FlutterMethodChannel(name: CHANNEL, binaryMessenger: messenger)
        backendChannel = channel
        if !pendingSessionGrantEvents.isEmpty {
            let events = pendingSessionGrantEvents
            pendingSessionGrantEvents.removeAll()
            for event in events {
                channel.invokeMethod("extensionSessionGrantCompleted", arguments: event)
            }
        }
        let downloadProgressEvents = FlutterEventChannel(name: DOWNLOAD_PROGRESS_STREAM_CHANNEL, binaryMessenger: messenger)
        let libraryScanProgressEvents = FlutterEventChannel(name: LIBRARY_SCAN_PROGRESS_STREAM_CHANNEL, binaryMessenger: messenger)

        channel.setMethodCallHandler { [weak self] call, result in
            self?.handleMethodCall(call: call, result: result)
        }
        downloadProgressEvents.setStreamHandler(
            ClosureStreamHandler(
                onListen: { [weak self] _, events in
                    self?.startDownloadProgressStream(events)
                    return nil
                },
                onCancel: { [weak self] _ in
                    self?.stopDownloadProgressStream()
                    return nil
                }
            )
        )
        libraryScanProgressEvents.setStreamHandler(
            ClosureStreamHandler(
                onListen: { [weak self] _, events in
                    self?.startLibraryScanProgressStream(events)
                    return nil
                },
                onCancel: { [weak self] _ in
                    self?.stopLibraryScanProgressStream()
                    return nil
                }
            )
        )

        playbackNotification = PlaybackNotificationBridge(messenger: messenger)
        linkNowPlaying = LinkNowPlayingBridge(messenger: messenger)
        audioRouteInfo = AudioRouteInfoBridge(messenger: messenger)
        spatialAudio = SpatialAudioBridge(messenger: messenger)
        musicHaptics = MusicHapticsBridge(messenger: messenger)
        audioOutput = AudioOutputBridge(messenger: messenger) { [weak self] in self?.activeWindow }
        castOutput = CastOutputPlugin(messenger: messenger)
        linkHost = LinkHostPlugin(messenger: messenger)

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.didEnterBackground() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.willEnterForeground() }
        })
        observers.append(center.addObserver(
            forName: MornyeHostNotification.openURL, object: nil, queue: .main
        ) { [weak self] note in
            guard let url = note.userInfo?["url"] as? URL else { return }
            let reply = note.userInfo?["reply"] as? (Bool) -> Void
            Task { @MainActor in
                guard let self else { reply?(false); return }
                let handled = self.handleAudioOpen(url: url) || self.handleExtensionOAuthRedirect(url: url)
                reply?(handled)
            }
        })
        observers.append(center.addObserver(
            forName: MornyeHostNotification.playerCommand, object: nil, queue: .main
        ) { note in
            let command = note.userInfo?["command"] as? String ?? ""
            let reply = note.userInfo?["reply"] as? (Bool) -> Void
            Task { @MainActor in
                let handled = await PlayerWidgetBridge.shared.perform(command)
                reply?(handled)
            }
        })
    }

    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        stopDownloadProgressStream()
        stopLibraryScanProgressStream()
    }

    /// The window of the foreground scene. Echo uses the UIScene lifecycle.
    var activeWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return active?.windows.first { $0.isKeyWindow } ?? active?.windows.first
    }

    /// The view controller on top, where Mornye's sheets are presented.
    var topViewController: UIViewController? {
        var top = activeWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    /// Keep imported documents readable after the sender releases its grant.
    func handleAudioOpen(url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let allowed = ["flac", "alac", "wav", "aiff", "aif", "opus", "ogg", "mp3", "aac", "m4a"]
        guard allowed.contains(url.pathExtension.lowercased()) else { return false }
        audioOpenQueue.async { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("open_audio", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            let target = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var coordinationError: NSError?
                var copyError: Error?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
                    do { try FileManager.default.copyItem(at: readable, to: target) }
                    catch { copyError = error }
                }
                if let error = coordinationError ?? copyError as NSError? { throw error }
            } catch {
                // Deliver the failed path as well so Flutter shows its normal
                // cannot-open feedback instead of silently ignoring the request.
                NSLog("Could not import audio document: %@", error.localizedDescription)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let files = [target.path]
                if self.audioOpenReady {
                    self.audioOpenChannel?.invokeMethod("open", arguments: files)
                } else {
                    if self.pendingAudio.count >= 32 { self.pendingAudio.removeFirst() }
                    self.pendingAudio.append(files)
                }
            }
        }
        return true
    }

    /// Extension return URLs:
    /// - OAuth: mornye://callback?code=...&state=<one_time_nonce>
    /// - Signed session: mornye://session-grant?grant=...&state=<one_time_nonce>
    @discardableResult
    func handleExtensionOAuthRedirect(url: URL) -> Bool {
        if url.scheme == "mornye", url.host == "player" {
            NotificationCenter.default.post(name: MornyeHostNotification.present, object: nil)
            Task { _ = await PlayerWidgetBridge.shared.perform("open") }
            return true
        }
        guard let route = ExtensionCallbackParser.parse(url) else { return false }
        streamQueue.async {
            var extensionId = ""
            do {
                try self.coreBackend.completeAuthCallback(state: route.state, code: route.code, sessionGrant: route.isSessionGrant) {
                    extensionId = $0
                }
                if route.isSessionGrant {
                    DispatchQueue.main.async { [weak self] in
                        self?.notifySessionGrantCompleted(extensionId: extensionId)
                    }
                }
            } catch {
                if extensionId.isEmpty {
                    NSLog("Mornye: Rejected invalid or expired extension callback")
                } else {
                    NSLog("Mornye: Extension callback failed (code \((error as NSError).code))")
                }
            }
        }
        return true
    }

    private func notifySessionGrantCompleted(extensionId: String) {
        let payload: [String: Any] = [
            "extension_id": extensionId,
            "success": true,
        ]
        if let channel = backendChannel {
            channel.invokeMethod("extensionSessionGrantCompleted", arguments: payload)
        } else {
            pendingSessionGrantEvents.append(payload)
        }
    }

    private func startDownloadProgressStream(_ eventSink: @escaping FlutterEventSink) {
        downloadProgressSubscription.start(eventSink)
    }

    private func stopDownloadProgressStream() {
        downloadProgressSubscription.stop()
    }

    private func startLibraryScanProgressStream(_ eventSink: @escaping FlutterEventSink) {
        stopLibraryScanProgressStream()
        libraryScanProgressGeneration &+= 1
        let generation = libraryScanProgressGeneration
        libraryScanProgressEventSink = eventSink
        lastLibraryScanProgressPayload = nil

        let timer = DispatchSource.makeTimerSource(queue: streamQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(800))
        var lastPayload: String?
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let payload = (try? self.coreBackend.getLibraryScanProgress()) ?? "{}"
            guard payload != lastPayload else { return }
            lastPayload = payload
            let parsed = self.parseJsonPayload(payload)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.libraryScanProgressGeneration == generation else { return }
                self.lastLibraryScanProgressPayload = payload
                eventSink(parsed)
            }
        }
        libraryScanProgressTimer = timer
        timer.resume()
    }

    private func stopLibraryScanProgressStream() {
        libraryScanProgressGeneration &+= 1
        libraryScanProgressTimer?.setEventHandler {}
        libraryScanProgressTimer?.cancel()
        libraryScanProgressTimer = nil
        libraryScanProgressEventSink = nil
        lastLibraryScanProgressPayload = nil
    }

    private func parseJsonPayload(_ payload: String) -> Any {
        guard let data = payload.data(using: .utf8) else {
            return payload
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            return payload
        }
    }

    private func bridgeJsonResult(_ payload: String) -> Any {
        if payload.utf8.count < LARGE_JSON_RESULT_FILE_THRESHOLD_BYTES {
            return payload
        }

        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("bridge_json_\(UUID().uuidString).json")
            try payload.write(to: url, atomically: true, encoding: .utf8)
            return [LARGE_JSON_RESULT_FILE_KEY: url.path]
        } catch {
            NSLog("Mornye: failed to spill large bridge JSON result to file: \(error.localizedDescription)")
            return payload
        }
    }

    private func handleMethodCall(call: FlutterMethodCall, result: @escaping FlutterResult) {
        let osMethods: Set<String> = ["getBackendImplementations", "startWebAuthSession", "beginBackgroundDownloadTask", "endBackgroundDownloadTask",
            "startBackgroundWork", "updateBackgroundWork", "stopBackgroundWork",
            "pickIosDirectory", "startAccessingIosBookmark", "stopAccessingIosBookmark", "downloadCoverToFile", "releaseMemory", "releaseMemoryUnderPressure",
            "setLibraryCoverCacheDir", "scanLibraryFolderToNDJSONFile", "scanLibraryFolderIncremental",
            "getLibraryScanProgress", "cancelLibraryScan", "pauseLibraryScan", "resumeLibraryScan",
            "parseCueSheet", "extractCoverToFile",
            "rewriteSplitArtistTags", "writeM4AFreeformTags", "ensureAC4Config", "writeAC4Metadata", "reEnrichFile",
            "checkHiResAuthenticity"]
        if call.method == "setScreenAwake" {
            let args = call.arguments as? [String: Any]
            UIApplication.shared.isIdleTimerDisabled = args?["enabled"] as? Bool ?? false
            result(nil)
            return
        }
        if !osMethods.contains(call.method) {
            if call.method == "cancelNativeDataJob" {
                do {
                    result(try coreBackend.invokeApplication(method: call.method, arguments: call.arguments))
                } catch {
                    result(FlutterError(code: "ERROR", message: error.localizedDescription, details: nil))
                }
                return
            }
            let arguments: Any?
            do {
                arguments = try coreBackend.prepareApplicationArguments(method: call.method, arguments: call.arguments)
            } catch {
                result(FlutterError(code: "ERROR", message: error.localizedDescription, details: nil))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let value = try self.coreBackend.invokeApplication(method: call.method, arguments: arguments)
                    let response = call.method == "runNativeDataJob" && value is String
                        ? self.bridgeJsonResult(value as! String) : value
                    DispatchQueue.main.async { result(response) }
                } catch {
                    DispatchQueue.main.async { result(FlutterError(code: "ERROR", message: error.localizedDescription, details: nil)) }
                }
            }
            return
        }
        switch call.method {
        case "beginBackgroundDownloadTask":
            downloadsActive = true
            // Request the assertion before the long-running backend call starts.
            // Waiting for applicationDidEnterBackground is too late: iOS may
            // suspend the process before the assertion is granted.
            beginBackgroundDownloadTask()
            result(nil)
            return
        case "endBackgroundDownloadTask":
            downloadsActive = false
            endBackgroundDownloadTask()
            result(nil)
            return
        case "startBackgroundWork":
            let kind = (call.arguments as? [String: Any])?["kind"] as? String ?? ""
            beginBackgroundWorkTask(kind: kind)
            result(true)
            return
        case "updateBackgroundWork":
            result(nil)
            return
        case "stopBackgroundWork":
            let kind = (call.arguments as? [String: Any])?["kind"] as? String ?? ""
            endBackgroundWorkTask(kind: kind)
            result(nil)
            return
        case "pickIosDirectory":
            pickIosDirectory(result: result)
            return
        case "startWebAuthSession":
            let args = call.arguments as? [String: Any] ?? [:]
            let urlString = (args["url"] as? String) ?? ""
            let callbackScheme = (args["callback_scheme"] as? String) ?? "mornye"
            startWebAuthSession(urlString: urlString, callbackScheme: callbackScheme, result: result)
            return
        default:
            break
        }

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let response = try self.invokeOsMethod(call: call)
                DispatchQueue.main.async {
                    result(response)
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(code: "ERROR", message: error.localizedDescription, details: nil))
                }
            }
        }
    }

    /// Runs a verification/OAuth page inside ASWebAuthenticationSession. The
    /// session intercepts the callback scheme in-process, so the flow
    /// completes even where the app's scheme is not registered with iOS. The
    /// callback URL is fed into the same deep-link handler the OS path uses.
    private func startWebAuthSession(
        urlString: String,
        callbackScheme: String,
        result: @escaping FlutterResult
    ) {
        guard let url = URL(string: urlString), url.scheme?.lowercased() == "https" else {
            result(false)
            return
        }
        let scheme = callbackScheme.isEmpty ? "mornye" : callbackScheme
        // Inside Echo: Echo's own browser shows the page first. Only when Echo
        // does not answer (or cannot show it) does the system session run.
        let once = MornyeHostOnce()
        let reply: (Bool) -> Void = { [weak self] shown in
            Task { @MainActor in
                guard !once.done else { return }
                once.done = true
                if shown {
                    result(true)
                } else {
                    self?.startSystemWebAuthSession(url: url, scheme: scheme, result: result)
                }
            }
        }
        NotificationCenter.default.post(
            name: MornyeHostNotification.openVerificationPage, object: nil,
            userInfo: ["url": url, "callbackScheme": scheme, "reply": reply]
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard !once.done else { return }
            once.done = true
            self?.startSystemWebAuthSession(url: url, scheme: scheme, result: result)
        }
    }

    /// The system's own web auth session, used when Echo cannot show the page.
    private func startSystemWebAuthSession(url: URL, scheme: String, result: @escaping FlutterResult) {
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: scheme
        ) { [weak self] callbackURL, error in
            self?.activeWebAuthSession = nil
            guard let callbackURL = callbackURL else {
                if let error = error {
                    NSLog("Mornye: web auth session ended: \(error.localizedDescription)")
                }
                return
            }
            _ = self?.handleExtensionOAuthRedirect(url: callbackURL)
        }
        session.presentationContextProvider = self
        // Share Safari's cookie store so captcha providers see an established
        // browsing context instead of a blank ephemeral one.
        session.prefersEphemeralWebBrowserSession = false
        activeWebAuthSession = session
        let started = session.start()
        if !started {
            activeWebAuthSession = nil
        }
        result(started)
    }

    func didEnterBackground() {
        if downloadsActive {
            beginBackgroundDownloadTask()
        }
    }

    func willEnterForeground() {
        endBackgroundDownloadTask()
    }

    private func beginBackgroundDownloadTask() {
        if downloadBackgroundTask != .invalid { return }
        downloadBackgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "MornyeDownloads"
        ) { [weak self] in
            if self?.downloadsActive == true, Self.hostKeepsAppRunning() {
                // Echo holds its own background time: the downloads continue,
                // only this grace-period assertion ends.
                NSLog("Mornye: download grace period ended; Echo keeps downloads running")
            } else if self?.downloadsActive == true {
                NSLog("Mornye: download background task expired")
                // Flutter channel delivery is asynchronous and iOS may suspend
                // us immediately after this callback. Cancel live requests
                // synchronously first; Dart then persists/requeues the items.
                let cancelledItemIDs = (try? self?.coreBackend.cancelActiveDownloads()) ?? "[]"
                self?.backendChannel?.invokeMethod(
                    "iosBackgroundDownloadExpired",
                    arguments: cancelledItemIDs
                )
            }
            self?.endBackgroundDownloadTask()
        }
    }

    /// Asks Echo, synchronously, whether it keeps the app running in the background.
    private static func hostKeepsAppRunning() -> Bool {
        var keepsRunning = false
        let reply: (Bool) -> Void = { keepsRunning = $0 }
        NotificationCenter.default.post(
            name: MornyeHostNotification.backgroundExpiring, object: nil,
            userInfo: ["reply": reply]
        )
        return keepsRunning
    }

    private func endBackgroundDownloadTask() {
        if downloadBackgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(downloadBackgroundTask)
            downloadBackgroundTask = .invalid
        }
    }

    /// iOS grants a short grace period after the app leaves the foreground,
    /// enough for a screen lock during a small scan. On expiry a scan is
    /// cancelled cleanly instead of being suspended mid-write.
    private func beginBackgroundWorkTask(kind: String) {
        guard !kind.isEmpty, backgroundWorkTasks[kind] == nil else { return }
        backgroundWorkTasks[kind] = UIApplication.shared.beginBackgroundTask(
            withName: "Mornye-\(kind)"
        ) { [weak self] in
            NSLog("Mornye: \(kind) background task expired")
            if kind == "library_scan" {
                try? self?.coreBackend.cancelLibraryScan()
            }
            self?.endBackgroundWorkTask(kind: kind)
        }
    }

    private func endBackgroundWorkTask(kind: String) {
        guard let task = backgroundWorkTasks.removeValue(forKey: kind) else { return }
        if task != .invalid {
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private func invokeOsMethod(call: FlutterMethodCall) throws -> Any? {

        switch call.method {
        case "getBackendImplementations":
            return [
                "filename": coreBackend.implementation,
                "file_metadata": coreBackend.fileMetadataImplementation(path: (call.arguments as? [String: Any])?["file_path"] as? String ?? ""),
                "extensions": coreBackend.implementation,
                "downloads": coreBackend.implementation,
            ]

        case "rewriteSplitArtistTags":
            let args = call.arguments as! [String: Any]
            let filePath = args["file_path"] as! String
            let artist = args["artist"] as! String
            let albumArtist = args["album_artist"] as! String
            return try coreBackend.rewriteSplitArtistTags(path: filePath, artist: artist, albumArtist: albumArtist)

        case "writeM4AFreeformTags":
            let args = call.arguments as! [String: Any]
            return try coreBackend.writeM4aFreeformTags(path: args["file_path"] as! String, metadataJson: args["metadata_json"] as? String ?? "{}")

        case "ensureAC4Config":
            let args = call.arguments as! [String: Any]
            return try coreBackend.ensureAc4Config(path: args["file_path"] as! String, reference: args["source_path"] as? String ?? "")

        case "writeAC4Metadata":
            let args = call.arguments as! [String: Any]
            return try coreBackend.writeAc4Metadata(path: args["file_path"] as! String, metadataJson: args["metadata_json"] as? String ?? "{}", coverPath: args["cover_path"] as? String ?? "")

        case "downloadCoverToFile":
            let args = call.arguments as! [String: Any]
            let coverURL = args["cover_url"] as! String
            let outputPath = args["output_path"] as! String
            let maxDimension = max(0, (args["max_dimension"] as? NSNumber)?.int64Value ?? 0)
            let temporary = outputPath.isEmpty ? try coreBackend.createTemporaryMediaFile(prefix: "cover_", suffix: ".jpg") : nil
            do {
                try coreBackend.downloadCoverToFileSized(url: coverURL, outputPath: temporary?.path ?? outputPath, maxDimension: maxDimension)
            } catch {
                if let temporary = temporary { try? FileManager.default.removeItem(at: temporary) }
                throw error
            }
            if let temporary = temporary {
                return String(decoding: try JSONSerialization.data(withJSONObject: ["success": true, "file_path": temporary.path]), as: UTF8.self)
            }
            return "{\"success\":true}"

        case "extractCoverToFile":
            let args = call.arguments as! [String: Any]
            let audioPath = args["audio_path"] as! String
            let outputPath = args["output_path"] as! String
            try coreBackend.extractCoverToFile(audioPath: audioPath, outputPath: outputPath)
            return "{\"success\":true}"

        case "reEnrichFile":
            let args = call.arguments as! [String: Any]
            let requestJson = args["request_json"] as? String ?? "{}"
            return try coreBackend.reEnrichFile(requestJson: requestJson)

        case "checkHiResAuthenticity":
            let args = call.arguments as! [String: Any]
            let filePath = args["file_path"] as! String
            return try coreBackend.checkHiResAuthenticity(path: filePath, optionsJson: args["options_json"] as? String ?? "")

        case "releaseMemory":
            try coreBackend.releaseIdleResources()
            return nil

        case "releaseMemoryUnderPressure":
            try coreBackend.releaseMemoryUnderPressure()
            NSLog("Mornye: Backend memory pressure release completed")
            return nil

        case "setLibraryCoverCacheDir":
            let args = call.arguments as! [String: Any]
            let cacheDir = args["cache_dir"] as! String
            try coreBackend.setLibraryCoverCacheDirectory(path: cacheDir)
            return nil

        case "scanLibraryFolderToNDJSONFile":
            guard
                let args = call.arguments as? [String: Any],
                let folderPath = args["folder_path"] as? String,
                !folderPath.isEmpty,
                let outputPath = args["output_path"] as? String,
                !outputPath.isEmpty
            else {
                throw invalidArgumentsError(call.method)
            }
            let count = try coreBackend.scanLibraryFolderToNdjsonFile(folder: folderPath, output: outputPath)
            guard let progress = parseJsonPayload(try coreBackend.getLibraryScanProgress()) as? [String: Any],
                  let errorCount = progress["error_count"] as? Int else {
                throw invalidArgumentsError("scanLibraryFolderToNDJSONFile: missing scan summary")
            }
            return ["path": outputPath, "count": count, "error_count": errorCount]

        case "scanLibraryFolderIncremental":
            let args = call.arguments as! [String: Any]
            let folderPath = args["folder_path"] as! String
            let existingFiles = args["existing_files"] as? String ?? "{}"
            return bridgeJsonResult(try coreBackend.scanLibraryFolderIncremental(folder: folderPath, existing: existingFiles))

        case "getLibraryScanProgress":
            return parseJsonPayload(try coreBackend.getLibraryScanProgress())

        case "cancelLibraryScan":
            try coreBackend.cancelLibraryScan()
            return nil

        case "pauseLibraryScan":
            try coreBackend.pauseLibraryScan()
            return nil

        case "resumeLibraryScan":
            try coreBackend.resumeLibraryScan()
            return nil

        case "startAccessingIosBookmark":
            guard
                let args = call.arguments as? [String: Any],
                let bookmarkBase64 = args["bookmark"] as? String,
                !bookmarkBase64.isEmpty
            else {
                throw invalidArgumentsError(call.method)
            }
            return try startAccessingIosBookmark(bookmarkBase64)

        case "stopAccessingIosBookmark":
            guard
                let args = call.arguments as? [String: Any],
                let token = args["token"] as? String,
                !token.isEmpty
            else {
                throw invalidArgumentsError(call.method)
            }
            stopAccessingIosBookmark(token: token)
            return nil

        case "parseCueSheet":
            let args = call.arguments as! [String: Any]
            let cuePath = args["cue_path"] as! String
            let audioDir = args["audio_dir"] as? String ?? ""
            return try coreBackend.parseCueSheet(path: cuePath, audioDirectory: audioDir)

        default:
            throw NSError(
                domain: "Mornye",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Method not implemented: \(call.method)"]
            )
        }
    }

    // MARK: - Native Folder Picker

    /// Present a native folder picker and return `{path, bookmark}` where the
    /// security-scoped bookmark is created inside the picker callback, while
    /// the picker's access grant is still active. Returns nil on cancel.
    private func pickIosDirectory(result: @escaping FlutterResult) {
        if pendingDirectoryPickerResult != nil {
            result(FlutterError(
                code: "PICKER_ACTIVE",
                message: "A folder picker is already active",
                details: nil
            ))
            return
        }
        guard let topController = topViewController else {
            result(FlutterError(
                code: "NO_VIEW_CONTROLLER",
                message: "No view controller available to present the folder picker",
                details: nil
            ))
            return
        }
        pendingDirectoryPickerResult = result
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        // Opened without a folder the picker returns to its last tab, and on
        // Recents its Open button looks active but does nothing.
        picker.directoryURL = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first
        topController.present(picker, animated: true)
    }

    // MARK: - iOS Security-Scoped Bookmark Helpers

    private func invalidArgumentsError(_ method: String) -> NSError {
        return NSError(
            domain: "Mornye",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Invalid arguments for \(method)"]
        )
    }

    /// Starts an independently owned security-scoped lease.
    private func startAccessingIosBookmark(_ bookmarkBase64: String) throws -> [String: String] {
        guard let bookmarkData = Data(base64Encoded: bookmarkBase64) else {
            throw NSError(
                domain: "Mornye",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid base64 bookmark data"]
            )
        }

        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: bookmarkData,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw NSError(
                domain: "Mornye",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to resolve bookmark: \(error.localizedDescription)"]
            )
        }

        guard url.startAccessingSecurityScopedResource() else {
            throw NSError(
                domain: "Mornye",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to start accessing security-scoped resource at \(url.path)"]
            )
        }

        let scope: CoreDirectoryScope
        do {
            scope = try coreBackend.openDownloadDirectory(path: url.path)
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
        let token = UUID().uuidString
        securityScopedAccessLock.lock()
        securityScopedAccesses[token] = (url, scope)
        securityScopedAccessLock.unlock()
        return ["path": url.path, "token": token]
    }

    /// Releases only the lease identified by the caller's token.
    private func stopAccessingIosBookmark(token: String) {
        securityScopedAccessLock.lock()
        let lease = securityScopedAccesses.removeValue(forKey: token)
        securityScopedAccessLock.unlock()
        lease?.1.close()
        lease?.0.stopAccessingSecurityScopedResource()
    }
}

extension MornyeIosHostPlugin: ASWebAuthenticationPresentationContextProviding {
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return activeWindow ?? ASPresentationAnchor()
    }
}

extension MornyeIosHostPlugin: UIDocumentPickerDelegate {
    public func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        guard let result = pendingDirectoryPickerResult else { return }
        pendingDirectoryPickerResult = nil
        guard let url = urls.first else {
            result(nil)
            return
        }
        // The bookmark must be created from the picker's own URL while its
        // security-scoped grant is active; run off the main thread because
        // cloud/network providers (iCloud Drive, SMB) can perform blocking IPC.
        DispatchQueue.global(qos: .userInitiated).async {
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccess { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let bookmarkData = try url.bookmarkData(
                    options: [],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                let response: [String: Any] = [
                    "path": url.path,
                    "bookmark": bookmarkData.base64EncodedString(),
                ]
                DispatchQueue.main.async {
                    result(response)
                }
            } catch {
                let errorResponse = FlutterError(
                    code: "BOOKMARK_FAILED",
                    message: "Failed to create bookmark for \(url.path): \(error.localizedDescription)",
                    details: nil
                )
                DispatchQueue.main.async {
                    result(errorResponse)
                }
            }
        }
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pendingDirectoryPickerResult?(nil)
        pendingDirectoryPickerResult = nil
    }
}

private final class ClosureStreamHandler: NSObject, FlutterStreamHandler {
    typealias ListenHandler = (_ arguments: Any?, _ events: @escaping FlutterEventSink) -> FlutterError?
    typealias CancelHandler = (_ arguments: Any?) -> FlutterError?

    private let onListenHandler: ListenHandler
    private let onCancelHandler: CancelHandler

    init(
        onListen: @escaping ListenHandler,
        onCancel: @escaping CancelHandler = { _ in nil }
    ) {
        self.onListenHandler = onListen
        self.onCancelHandler = onCancel
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        onListenHandler(arguments, events)
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        onCancelHandler(arguments)
    }
}
