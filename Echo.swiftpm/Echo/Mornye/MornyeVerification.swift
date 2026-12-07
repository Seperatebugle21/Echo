#if ECHO_WITH_MORNYE
import Flutter
import SwiftUI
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
// Under the page Echo keeps a small panel open. When the page does not come
// back to Echo by itself, the user copies the link it ends with and taps
// Paste there: Echo reads the clipboard and finishes the check.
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

    /// The panel under the verification page, and the source it is for.
    private var panel: UIViewController?
    private var panelModel: MornyeVerificationPanelModel?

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

    /// Mornye's check for [extensionId] has ended.
    func ended(extensionId: String, verified: Bool) {
        guard let model = panelModel, model.extensionId == extensionId else { return }
        if verified {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.snappy) { model.state = .verified }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.closePanel(model)
            }
        } else {
            closePanel(model)
        }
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
            showing = id
            begin(id, name: request.name)
            return
        }
        showing = id

        let alert = UIAlertController(
            title: String(format: EchoLocalization.string("mornye_verify_title"), request.name),
            message: EchoLocalization.string("mornye_verify_message"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: EchoLocalization.string("mornye_verify_later"), style: .cancel) { [weak self] _ in
            self?.answer(id, false)
        })
        let verify = UIAlertAction(title: EchoLocalization.string("mornye_verify_action"), style: .default) { [weak self] _ in
            guard let self else { return }
            trusted.insert(id)
            // The panel comes once the alert has gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.begin(id, name: request.name) }
        }
        alert.addAction(verify)
        alert.preferredAction = verify
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        host.present(alert, animated: true)
    }

    /// Shows the panel, then lets Mornye open the page over it: the page
    /// must not race the panel's own presentation.
    private func begin(_ id: String, name: String, attempt: Int = 0) {
        if let old = panelModel { closePanel(old) }
        guard let host = Self.topViewController() else {
            if attempt < 6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.begin(id, name: name, attempt: attempt + 1)
                }
            } else {
                answer(id, true)
            }
            return
        }
        let model = MornyeVerificationPanelModel(extensionId: id, name: name)
        let controller = UIHostingController(rootView: MornyeVerificationPanel(model: model) { [weak self, weak model] in
            guard let model else { return }
            self?.closePanel(model)
        })
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 30
        }
        panel = controller
        panelModel = model
        host.present(controller, animated: true) { [weak self] in
            self?.answer(id, true)
        }
    }

    private func closePanel(_ model: MornyeVerificationPanelModel) {
        guard panelModel === model else { return }
        let controller = panel
        panel = nil
        panelModel = nil
        guard let controller, controller.presentingViewController != nil else { return }
        controller.dismiss(animated: true)
    }

    private func answer(_ id: String, _ allowed: Bool) {
        showing = nil
        let replies = requests.removeValue(forKey: id)?.replies ?? []
        order.removeAll { $0 == id }
        for reply in replies { reply(allowed) }
        // The next source's question comes once this one has gone.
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
        if top is UIAlertController || top?.isBeingPresented == true || top?.isBeingDismissed == true {
            return nil
        }
        return top
    }
}


// MARK: - The panel under the page

@MainActor
@Observable
final class MornyeVerificationPanelModel {
    enum State: Equatable {
        case waiting
        case checking
        case failed(String)
        case verified
    }

    let extensionId: String
    let name: String
    var state: State = .waiting

    init(extensionId: String, name: String) {
        self.extensionId = extensionId
        self.name = name
    }

    /// Finishes the check with the link the page ended on.
    func paste(_ text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            state = .failed("mornye_verify_paste_empty")
            return
        }
        state = .checking
        do {
            let result = try await MornyeDownloader.shared.call(
                "pasteVerification", ["extensionId": extensionId, "text": text]
            ) as? String
            switch result {
            case "ok":
                // Mornye's grant ends the check; `ended` shows it verified.
                withAnimation(.snappy) { state = .verified }
            case "mismatch":
                state = .failed("mornye_verify_paste_mismatch")
            case "noCallback":
                state = .failed("mornye_verify_paste_no_link")
            default:
                state = .failed("mornye_verify_paste_failed")
            }
        } catch {
            state = .failed("mornye_verify_paste_failed")
        }
        if case .failed = state {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    func reopen() {
        Task { _ = try? await MornyeDownloader.shared.call("openVerification", ["extensionId": extensionId]) }
    }
}

struct MornyeVerificationPanel: View {
    let model: MornyeVerificationPanelModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: model.state == .verified ? "checkmark.seal.fill" : "lock.shield.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(model.state == .verified ? Color.green : Color.accentColor)
                .contentTransition(.symbolEffect(.replace))
                .padding(.top, 26)

            VStack(spacing: 6) {
                Text(String(format: EchoLocalization.string("mornye_verify_panel_title"), model.name))
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(LocalizedStringKey(model.state == .verified ? "mornye_verify_panel_done" : "mornye_verify_panel_message"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)

            if model.state != .verified {
                VStack(spacing: 12) {
                    PasteButton(payloadType: String.self) { strings in
                        Task { @MainActor in await model.paste(strings.first ?? "") }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .tint(.accentColor)
                    .disabled(model.state == .checking)

                    if model.state == .checking {
                        ProgressView()
                    } else if case .failed(let key) = model.state {
                        Label(LocalizedStringKey(key), systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    HStack(spacing: 12) {
                        Button("mornye_verify_panel_reopen", systemImage: "safari") { model.reopen() }
                        Button("mornye_close", systemImage: "xmark") { close() }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.primary)
                    .font(.subheadline.weight(.semibold))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: model.state)
    }
}
#endif
