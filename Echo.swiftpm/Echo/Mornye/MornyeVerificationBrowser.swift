#if ECHO_WITH_MORNYE
import SwiftUI
import UIKit
import WebKit

// ============================================================
// MARK: - Echo's own browser for Mornye's verification pages
// ============================================================
//
// A source's check used to open in Safari's sign-in sheet or in another
// browser. At its end the page goes to a mornye:// link, and iOS handed that
// link to the Mornye app when it is installed too, never back to Echo. So the
// link had to be copied and pasted in Echo.
//
// Now the page opens here, in Echo. When it goes to the callback link, Echo
// stops that navigation and gives the link straight to the Mornye it hosts:
// nothing leaves the app and nothing needs pasting.

@MainActor
@Observable
final class MornyeBrowserModel {
    enum Phase: Equatable {
        case browsing
        case finishing
        case verified
        case failed
    }

    let callbackScheme: String
    let name: String
    private(set) var startURL: URL
    var phase: Phase = .browsing
    var title = ""
    var currentURL: URL?
    var progress: Double = 0
    var isLoading = false
    var canGoBack = false
    var canGoForward = false

    @ObservationIgnored weak var webView: WKWebView?
    /// The page went to the callback link.
    @ObservationIgnored var onCallback: ((URL) -> Void)?
    /// The person closed the browser.
    @ObservationIgnored var onClose: (() -> Void)?
    /// The browser left the screen, however it was closed.
    @ObservationIgnored var onGone: (() -> Void)?

    init(url: URL, callbackScheme: String, name: String) {
        startURL = url
        self.callbackScheme = callbackScheme.lowercased()
        self.name = name
    }

    var host: String {
        (currentURL ?? startURL).host(percentEncoded: false) ?? ""
    }

    var isSecure: Bool {
        (currentURL ?? startURL).scheme?.lowercased() == "https"
    }

    /// Opens another page in the same browser (a new check for the same source).
    func load(_ url: URL) {
        startURL = url
        phase = .browsing
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        if phase == .failed { phase = .browsing }
        if webView?.url == nil { webView?.load(URLRequest(url: startURL)) } else { webView?.reload() }
    }

    /// True for the link the page ends with, which Mornye completes the check with.
    func isCallback(_ url: URL) -> Bool {
        url.scheme?.lowercased() == callbackScheme
    }
}

/// The browser screen: the page, a thin progress line and a status card once
/// the check finishes.
struct MornyeVerificationBrowser: View {
    let model: MornyeBrowserModel

    var body: some View {
        NavigationStack {
            MornyeWebView(model: model)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if model.isLoading {
                        ProgressView(value: max(0.05, model.progress))
                            .progressViewStyle(.linear)
                            .tint(Color.accentColor)
                            .transition(.opacity)
                    }
                }
                .overlay {
                    if model.phase != .browsing {
                        statusCard.transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.25), value: model.phase)
                .animation(.easeOut(duration: 0.2), value: model.isLoading)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { model.onClose?() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("action_close")
                    }
                    ToolbarItem(placement: .principal) { addressBar }
                    ToolbarItem(placement: .topBarTrailing) { menu }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button { model.webView?.goBack() } label: { Image(systemName: "chevron.backward") }
                            .disabled(!model.canGoBack)
                            .accessibilityLabel("mornye_browser_back")
                        Button { model.webView?.goForward() } label: { Image(systemName: "chevron.forward") }
                            .disabled(!model.canGoForward)
                            .accessibilityLabel("mornye_browser_forward")
                        Spacer()
                        Button {
                            if model.isLoading { model.webView?.stopLoading() } else { model.reload() }
                        } label: {
                            Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                        }
                        .accessibilityLabel("mornye_browser_reload")
                    }
                }
        }
        .tint(.primary)
        .onDisappear { model.onGone?() }
    }

    private var addressBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: model.isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(model.isSecure ? Color.secondary : Color.orange)
                Text(verbatim: model.host)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if !model.name.isEmpty {
                Text(String(format: EchoLocalization.string("mornye_browser_subtitle"), model.name))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var menu: some View {
        Menu {
            Button("mornye_browser_reload", systemImage: "arrow.clockwise") { model.reload() }
            if let url = model.currentURL {
                Button("mornye_browser_copy_link", systemImage: "doc.on.doc") {
                    UIPasteboard.general.url = url
                }
                Button("mornye_browser_open_safari", systemImage: "safari") {
                    UIApplication.shared.open(url)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("player_more_options")
    }

    private var statusCard: some View {
        VStack(spacing: 12) {
            switch model.phase {
            case .finishing:
                ProgressView().controlSize(.large)
                Text("mornye_browser_finishing").font(.headline)
            case .verified:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, value: model.phase)
                Text("mornye_browser_verified").font(.headline)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("mornye_browser_failed")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("mornye_browser_reload") { model.reload() }
                    .buttonStyle(.glassProminent)
            case .browsing:
                EmptyView()
            }
        }
        .padding(24)
        .frame(maxWidth: 300)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .accessibilityElement(children: .combine)
    }
}

/// The web view itself. It keeps Safari-like cookies and identity (a shared
/// website data store and Safari's user agent suffix) so captcha checks see
/// an ordinary browser.
private struct MornyeWebView: UIViewRepresentable {
    let model: MornyeBrowserModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .automatic
        context.coordinator.observe(view)
        model.webView = view
        view.load(URLRequest(url: model.startURL))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        coordinator.observations.removeAll()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let model: MornyeBrowserModel
        var observations: [NSKeyValueObservation] = []

        init(model: MornyeBrowserModel) { self.model = model }

        func observe(_ view: WKWebView) {
            // WebKit reports these on the main thread.
            observations = [
                view.observe(\.estimatedProgress) { [weak self] view, _ in
                    MainActor.assumeIsolated { self?.model.progress = view.estimatedProgress }
                },
                view.observe(\.isLoading) { [weak self] view, _ in
                    MainActor.assumeIsolated { self?.model.isLoading = view.isLoading }
                },
                view.observe(\.title) { [weak self] view, _ in
                    MainActor.assumeIsolated { self?.model.title = view.title ?? "" }
                },
                view.observe(\.url) { [weak self] view, _ in
                    MainActor.assumeIsolated {
                        guard let self, let url = view.url, !self.model.isCallback(url) else { return }
                        self.model.currentURL = url
                    }
                },
                view.observe(\.canGoBack) { [weak self] view, _ in
                    MainActor.assumeIsolated { self?.model.canGoBack = view.canGoBack }
                },
                view.observe(\.canGoForward) { [weak self] view, _ in
                    MainActor.assumeIsolated { self?.model.canGoForward = view.canGoForward }
                },
            ]
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .allow }
            // The check's last step: keep it in Echo instead of letting iOS pick an app.
            if model.isCallback(url) {
                model.onCallback?(url)
                return .cancel
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if ["http", "https", "about", "data", "blob"].contains(scheme) {
                // Pages that open a new window stay in this one.
                if navigationAction.targetFrame == nil {
                    webView.load(navigationAction.request)
                    return .cancel
                }
                return .allow
            }
            // Mail, phone and other apps' links open outside, as in Safari.
            await UIApplication.shared.open(url)
            return .cancel
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: any Error) {
            // A server redirect to the callback link can end here instead of in the policy check.
            let nsError = error as NSError
            if let failing = nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL, model.isCallback(failing) {
                model.onCallback?(failing)
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url, model.isCallback(url) {
                model.onCallback?(url)
            } else {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }
}

#endif
