#if ECHO_WITH_MORNYE
import Flutter
import FlutterPluginRegistrant
import SwiftUI
import UIKit

// ============================================================
// MARK: - Engine
// ============================================================

/// The one Flutter engine that runs Mornye inside Echo. It starts the first
/// time Mornye is needed (its screen, its widget, a mornye:// link) and then
/// keeps running, so Mornye's music and downloads continue after its screen
/// closes. Mornye's native side (backend, channels, widgets, cast, Link) is
/// the mornye_ios_host plugin; Echo and it talk through notifications.
@MainActor
final class MornyeEngine {

    static let shared = MornyeEngine()

    private enum Name {
        static let openURL = Notification.Name("MornyeHostOpenURL")
        static let playerCommand = Notification.Name("MornyeHostPlayerCommand")
        static let present = Notification.Name("MornyeHostPresent")
        static let playback = Notification.Name("MornyeHostPlayback")
        static let backgroundExpiring = Notification.Name("MornyeHostBackgroundExpiring")
    }

    private(set) var engine: FlutterEngine?
    /// Fetch's Mornye downloader talks to Mornye's Dart side over this.
    private var downloader: FlutterMethodChannel?
    private var observers: [NSObjectProtocol] = []
    /// Whether Mornye played last and so holds the Lock Screen controls.
    private var mornyeOwnsAudio = false

    private init() {}

    @discardableResult
    func start() -> FlutterEngine {
        if let engine { return engine }
        // Headless execution lets a widget button run Mornye's player
        // before (or without) its screen.
        let engine = FlutterEngine(name: "mornye", project: nil, allowHeadlessExecution: true)
        engine.run()
        // Flutter refuses a handler before the engine runs. Set right after
        // run(), still before Dart's first message (that it is ready) can be
        // delivered: that comes on this thread once it is free again.
        let downloader = FlutterMethodChannel(
            name: "mornye/echo_downloader", binaryMessenger: engine.binaryMessenger
        )
        downloader.setMethodCallHandler { call, result in
            let event = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "event":
                MainActor.assumeIsolated { MornyeDownloader.shared.receive(event) }
                result(nil)
            case "verificationRequired":
                // Answered once the user chose, on Echo's own screen.
                MainActor.assumeIsolated {
                    MornyeVerification.shared.request(
                        extensionId: event["extensionId"] as? String ?? "",
                        name: event["name"] as? String ?? "",
                        reply: result
                    )
                }
            default:
                result(nil)
            }
        }
        self.downloader = downloader
        GeneratedPluginRegistrant.register(with: engine)
        self.engine = engine
        observe()
        return engine
    }

    /// The downloader's channel; starts Mornye when it is not running.
    func downloaderChannel() -> FlutterMethodChannel {
        start()
        return downloader!
    }

    /// Delivers a URL that belongs to Mornye (see MornyePresenter.handle).
    func open(_ url: URL) {
        start()
        NotificationCenter.default.post(name: Name.openURL, object: nil, userInfo: ["url": url])
    }

    /// Runs a playback command ("play", "pause", "toggle", "next",
    /// "previous", "open", "stop") in Mornye's player. Waits until Mornye's
    /// player is ready; returns whether it handled the command.
    func perform(_ command: String) async -> Bool {
        start()
        return await withCheckedContinuation { continuation in
            let reply: (Bool) -> Void = { continuation.resume(returning: $0) }
            NotificationCenter.default.post(
                name: Name.playerCommand, object: nil,
                userInfo: ["command": command, "reply": reply]
            )
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        // Verification pages open in Echo's own browser.
        MornyeVerification.shared.listenForPages()
        observers.append(center.addObserver(forName: Name.present, object: nil, queue: .main) { _ in
            Task { @MainActor in MornyePresenter.shared.isPresented = true }
        })
        observers.append(center.addObserver(forName: Name.playback, object: nil, queue: .main) { note in
            let playing = note.userInfo?["playing"] as? Bool ?? false
            guard playing else { return }
            Task { @MainActor in MornyeEngine.shared.mornyeStartedPlaying() }
        })
        // iOS ends the short grace period of Mornye's downloads after about half a
        // minute in the background. While Echo keeps the app running (a continued-
        // processing task for Fetch, or audio playing) Mornye must not cancel and pause
        // its queue then: the song would hang at 80–100 % and the next one would stay
        // "preparing" until Echo is opened again. Answered synchronously (queue nil).
        observers.append(center.addObserver(forName: Name.backgroundExpiring, object: nil, queue: nil) { note in
            let reply = note.userInfo?["reply"] as? (Bool) -> Void
            let keepsRunning = MainActor.assumeIsolated {
                FetchBackgroundState.continuedTaskRunning
                    || AudioPlayerManager.shared.isPlaying
                    || UIApplication.shared.applicationState == .active
            }
            reply?(keepsRunning)
        })
        AudioPlayerManager.playbackStarted = {
            Task { @MainActor in MornyeEngine.shared.echoStartedPlaying() }
        }
    }

    // ========================================================
    // MARK: - Audio handoff
    // ========================================================
    //
    // Echo and Mornye share one audio session and one set of Lock Screen
    // controls. Whichever starts playing takes them: the other pauses (Echo)
    // or stops while keeping its queue (Mornye).

    private func mornyeStartedPlaying() {
        mornyeOwnsAudio = true
        let player = AudioPlayerManager.shared
        if player.isPlaying {
            player.setPlaybackDesired(false)
        }
        player.releaseRemoteCommands()
    }

    private func echoStartedPlaying() {
        guard mornyeOwnsAudio else { return }
        mornyeOwnsAudio = false
        let reclaim = { AudioPlayerManager.shared.reclaimRemoteCommands() }
        reclaim()
        // Stopping Mornye's player clears the targets of every command, Echo's
        // included, so take them back once it has stopped.
        Task { @MainActor in
            _ = await perform("stop")
            reclaim()
            try? await Task.sleep(for: .seconds(1))
            if !mornyeOwnsAudio { reclaim() }
        }
    }
}


// ============================================================
// MARK: - Screen
// ============================================================

/// Mornye's Flutter UI, full screen, with a button back to Echo.
struct MornyeScreen: UIViewControllerRepresentable {

    let onClose: () -> Void

    func makeUIViewController(context: Context) -> MornyeHostViewController {
        MornyeHostViewController(onClose: onClose)
    }

    func updateUIViewController(_ controller: MornyeHostViewController, context: Context) {
        controller.onClose = onClose
    }
}

final class MornyeHostViewController: UIViewController {

    var onClose: () -> Void
    private var flutterController: FlutterViewController?
    private let closeButton = UIButton(type: .system)
    private static let positionKey = "mornye.closeButtonPosition"

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        addCloseButton()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if flutterController == nil { attachFlutter() }
    }

    override var childForStatusBarStyle: UIViewController? { flutterController }
    override var childForHomeIndicatorAutoHidden: UIViewController? { flutterController }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Only one view can show an engine. Release it so the next time
        // Mornye opens it attaches again; the engine (and its music) runs on.
        detachFlutter()
    }

    private func attachFlutter() {
        let engine = MornyeEngine.shared.start()
        if engine.viewController != nil {
            engine.viewController = nil
        }
        let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(controller.view, at: 0)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: view.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        controller.didMove(toParent: self)
        flutterController = controller
        setNeedsStatusBarAppearanceUpdate()
    }

    private func detachFlutter() {
        guard let controller = flutterController else { return }
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        if let engine = MornyeEngine.shared.engine, engine.viewController === controller {
            engine.viewController = nil
        }
        flutterController = nil
    }

    // ========================================================
    // MARK: - Back to Echo
    // ========================================================
    //
    // A small floating button over Mornye's interface. Drag it out of the way
    // and it snaps to the nearest side, where it stays the next time.

    private func addCloseButton() {
        var configuration = UIButton.Configuration.glass()
        configuration.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        )
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = .label
        closeButton.configuration = configuration
        closeButton.accessibilityLabel = EchoLocalization.string("mornye_back_to_echo")
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .primaryActionTriggered)
        closeButton.frame = CGRect(x: 0, y: 0, width: 42, height: 42)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragCloseButton(_:)))
        closeButton.addGestureRecognizer(pan)
        view.addSubview(closeButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.bringSubviewToFront(closeButton)
        guard closeButton.gestureRecognizers?.contains(where: { $0.state == .changed }) != true else { return }
        closeButton.center = restingCenter(for: savedPosition())
    }

    /// The saved spot: which side (0 left, 1 right) and the height as a
    /// fraction of the free area. Defaults to the left, a little above middle.
    private func savedPosition() -> CGPoint {
        guard let values = UserDefaults.standard.array(forKey: Self.positionKey) as? [Double],
              values.count == 2 else { return CGPoint(x: 0, y: 0.42) }
        return CGPoint(x: values[0], y: values[1])
    }

    private func restingCenter(for position: CGPoint) -> CGPoint {
        let area = view.bounds.inset(by: view.safeAreaInsets).insetBy(dx: 8, dy: 8)
        let half = closeButton.bounds.width / 2
        let x = position.x < 0.5 ? area.minX + half : area.maxX - half
        let y = area.minY + half + (area.height - 2 * half) * min(max(position.y, 0), 1)
        return CGPoint(x: x, y: y)
    }

    @objc private func dragCloseButton(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .changed:
            let translation = pan.translation(in: view)
            closeButton.center.x += translation.x
            closeButton.center.y += translation.y
            pan.setTranslation(.zero, in: view)
        case .ended, .cancelled:
            let area = view.bounds.inset(by: view.safeAreaInsets).insetBy(dx: 8, dy: 8)
            let half = closeButton.bounds.width / 2
            let side: Double = closeButton.center.x < view.bounds.midX ? 0 : 1
            let height = max(area.height - 2 * half, 1)
            let fraction = Double((closeButton.center.y - area.minY - half) / height)
            let position = CGPoint(x: side, y: min(max(fraction, 0), 1))
            UserDefaults.standard.set([position.x, position.y], forKey: Self.positionKey)
            UIView.animate(
                withDuration: 0.35, delay: 0,
                usingSpringWithDamping: 0.8, initialSpringVelocity: 0.4
            ) {
                self.closeButton.center = self.restingCenter(for: position)
            }
        default:
            break
        }
    }
}


// ============================================================
// MARK: - Widget commands
// ============================================================

/// Runs a command from Mornye's Home Screen widget in Mornye's player.
/// Used by PlayerControlIntent, which runs in Echo's process.
enum MornyeWidgetCommands {

    static func perform(_ command: String) async -> Bool {
        await MornyeEngine.shared.perform(command)
    }
}
#endif
