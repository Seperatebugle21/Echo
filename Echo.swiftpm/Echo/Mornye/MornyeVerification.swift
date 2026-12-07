#if ECHO_WITH_MORNYE
import Flutter
import UIKit

// ============================================================
// MARK: - Verification of Mornye's sources
// ============================================================
//
// Some of Mornye's sources ask, now and then, for a short check in a web
// page before they hand out songs. Mornye opened that check only on its own
// screen, which Echo seldom shows, so a download stood still at 5 % until
// Mornye was opened. Now Echo asks on whatever screen is open, and the check
// opens right over it.
//
// One check serves every song that waits for that source (Mornye joins
// them), and the source keeps the session it gets from it, so the next songs
// download without asking. Once a source was verified here, later checks for
// it open at once, without asking first.

@MainActor
final class MornyeVerification {

    static let shared = MornyeVerification()

    private struct Request {
        let name: String
        var replies: [FlutterResult]
    }

    /// Waiting requests by source id, in the order they came.
    private var requests: [String: Request] = [:]
    private var order: [String] = []
    private var showing: String?
    private var activeObserver: NSObjectProtocol?

    private static let trustedKey = "mornyeVerifiedSources"

    /// Sources verified before; their checks open without asking.
    private var trusted: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.trustedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: Self.trustedKey) }
    }

    private init() {}

    /// Mornye's downloads wait for [extensionId]'s check: asks to open it.
    /// [reply] gets whether Mornye may open it now.
    func request(extensionId: String, name: String, reply: @escaping FlutterResult) {
        let id = extensionId.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { reply(false); return }
        if requests[id] != nil {
            requests[id]?.replies.append(reply)
        } else {
            requests[id] = Request(name: name.isEmpty ? id : name, replies: [reply])
            order.append(id)
        }
        showNext()
    }

    private func showNext() {
        guard showing == nil, let id = order.first, let request = requests[id] else { return }
        // A page can only open while Echo is in front; wait for that.
        guard UIApplication.shared.applicationState == .active else {
            waitUntilActive()
            return
        }
        // Another alert is up: ask once it has gone.
        guard let host = Self.topViewController() else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.showNext() }
            return
        }
        if trusted.contains(id) {
            answer(id, true)
            return
        }
        showing = id

        let alert = UIAlertController(
            title: String(format: EchoLocalization.string("mornye_verify_title"), request.name),
            message: EchoLocalization.string("mornye_verify_message"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: EchoLocalization.string("mornye_verify_later"), style: .cancel) { [weak self] _ in
            self?.showing = nil
            self?.answer(id, false)
        })
        let verify = UIAlertAction(title: EchoLocalization.string("mornye_verify_action"), style: .default) { [weak self] _ in
            guard let self else { return }
            showing = nil
            trusted.insert(id)
            answer(id, true)
        }
        alert.addAction(verify)
        alert.preferredAction = verify
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        host.present(alert, animated: true)
    }

    private func answer(_ id: String, _ allowed: Bool) {
        let replies = requests.removeValue(forKey: id)?.replies ?? []
        order.removeAll { $0 == id }
        for reply in replies { reply(allowed) }
        // The next source's question comes once this alert has gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.showNext()
        }
    }

    private func waitUntilActive() {
        guard activeObserver == nil else { return }
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.activeObserver { NotificationCenter.default.removeObserver(observer) }
                self.activeObserver = nil
                // Let the app's screens settle before an alert slides in.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showNext() }
            }
        }
    }

    /// Where an alert shows now: the topmost screen of Echo's active window.
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        if top is UIAlertController { return nil }
        return top
    }
}
#endif
