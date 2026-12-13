import SwiftUI
import CoreImage.CIFilterBuiltins
import VisionKit

// ============================================================
// MARK: - Share menu
// ============================================================

/// The share options for a playlist, song, album or artist, for menus.
/// Everything is worked out when an option is picked, so long lists of
/// albums or artists with this menu stay fast.
struct EchoShareMenuItems: View {
    let subject: EchoShareSubject
    let showQR: () -> Void

    var body: some View {
        if EchoOnline.shared.isSignedIn {
            Button("online_send_to_friends", systemImage: "paperplane") { OnlineSendSheet.present(subject) }
        }
        Button("share_qr", systemImage: "qrcode") { showQR() }
        Button("share_send", systemImage: "square.and.arrow.up") {
            let songs = subject.songs
            EchoActivitySheet.present(subject.text(songs: songs, link: EchoShareLink.url(for: subject.payload(songs: songs))))
        }
        Button("share_copy_link", systemImage: "link") {
            if let link = EchoShareLink.url(for: subject.payload(songs: subject.songs)) {
                UIPasteboard.general.string = link.absoluteString
            }
        }
        if subject.kind != .song {
            Button("share_as_text", systemImage: "list.bullet") {
                EchoActivitySheet.present(subject.text(songs: subject.songs, link: nil))
            }
        }
    }
}

/// The system share sheet, shown over whatever is on screen.
enum EchoActivitySheet {
    @MainActor static func present(_ text: String) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        // A context menu closes first; present once it has.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { top.present(controller, animated: true) }
    }
}

/// A share button with its options; the QR code opens in a sheet.
struct EchoShareButton: View {
    let subject: EchoShareSubject
    @State private var showQR = false

    var body: some View {
        Menu {
            EchoShareMenuItems(subject: subject) { showQR = true }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .accessibilityLabel(Text("share_title"))
        .sheet(isPresented: $showQR) { EchoShareQRView(subject: subject) }
    }
}

extension View {
    /// Presents the QR screen for a subject set from a context menu.
    func echoShareQR(_ subject: Binding<EchoShareSubject?>) -> some View {
        sheet(item: subject) { EchoShareQRView(subject: $0) }
    }
}

// ============================================================
// MARK: - QR code
// ============================================================

enum EchoQRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// The QR code and 6-digit code; while open, this phone hands the songs over on Wi-Fi.
struct EchoShareQRView: View {
    let subject: EchoShareSubject
    @State private var server = EchoShareServer()
    @State private var songs: [Song] = []
    @State private var qr: UIImage?
    @State private var link: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header

                    ZStack {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(.white)
                        if let qr {
                            Image(uiImage: qr)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .padding(18)
                                .accessibilityLabel(Text("share_qr"))
                        } else {
                            ProgressView().tint(.black)
                        }
                    }
                    .frame(width: 280, height: 280)
                    .shadow(color: .black.opacity(0.12), radius: 18, y: 8)

                    if server.host != nil {
                        VStack(spacing: 4) {
                            Text("share_code_label")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(verbatim: formatted(server.code))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                    }

                    status

                    if let link {
                        HStack(spacing: 12) {
                            ShareLink(item: subject.text(songs: songs, link: link)) {
                                Label("share_send", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                            }
                            Button {
                                UIPasteboard.general.string = link.absoluteString
                            } label: {
                                Label("share_copy_link", systemImage: "link")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Text("share_qr_footer")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
            }
            .navigationTitle("share_title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("action_done") { dismiss() }
                }
            }
            .echoBackground()
        }
        .presentationDragIndicator(.visible)
        .onAppear {
            songs = subject.songs
            server.start(subject: subject, songs: songs)
            refresh()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            server.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: server.host) { refresh() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let song = subject.artworkSong {
                SongCoverImage(song: song, pixels: 200)
                    .frame(width: 60, height: 60)
                    .clipShape(.rect(cornerRadius: subject.kind == .artist ? 30 : 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(subject.name)
                    .font(.headline)
                    .lineLimit(2)
                Text(subject.kind == .song ? (subject.subtitle ?? "") : String(format: EchoLocalization.string("fetch_collection_songs_count"), songs.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var status: some View {
        if server.failed {
            Label("share_no_wifi", systemImage: "wifi.slash")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        } else if server.host != nil {
            Label {
                Text(server.sent == 0
                     ? EchoLocalization.string("share_waiting")
                     : String(format: EchoLocalization.string("share_sent_count"), server.sent))
            } icon: {
                Image(systemName: "wifi")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.tint)
        }
    }

    private func refresh() {
        let payload = subject.payload(songs: songs, host: server.host)
        link = EchoShareLink.url(for: subject.payload(songs: songs))
        guard let url = EchoShareLink.qrURL(for: payload) else { return }
        qr = EchoQRCode.image(for: url.absoluteString)
    }

    private func formatted(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }
}

// ============================================================
// MARK: - Taking over a share
// ============================================================

/// Fetch → Take over: scan a QR code, type a code or paste a link.
struct EchoShareReceiveView: View {
    @State private var code = ""
    @State private var finding = false
    @State private var message: LocalizedStringKey?
    @State private var scanning = false
    @State private var payload: EchoSharePayload?
    @FocusState private var codeFocused: Bool
    private let finder = EchoShareFinder()

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text("share_receive_intro")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    scanning = true
                } label: {
                    Label("share_scan", systemImage: "camera.viewfinder")
                }
                .disabled(!EchoQRScanner.isAvailable)
            } footer: {
                if !EchoQRScanner.isAvailable { Text("share_scan_unavailable") }
            }

            Section {
                HStack {
                    TextField("share_code_placeholder", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(.title3.monospacedDigit())
                        .focused($codeFocused)
                        .onChange(of: code) { _, value in
                            let digits = String(value.filter(\.isNumber).prefix(6))
                            if digits != value { code = digits }
                            if digits.count == 6 { find() }
                        }
                    if finding { ProgressView() }
                }
            } header: {
                Text("share_code_header")
            } footer: {
                Text("share_code_footer")
            }

            Section {
                Button {
                    paste()
                } label: {
                    Label("share_paste_link", systemImage: "doc.on.clipboard")
                }
            }

            if let message {
                Section {
                    Text(message).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("share_receive_title")
        .navigationBarTitleDisplayMode(.inline)
        .echoBackground()
        .fullScreenCover(isPresented: $scanning) {
            EchoQRScannerScreen { text in
                scanning = false
                open(text)
            }
        }
        .navigationDestination(item: $payload) { EchoShareImportView(payload: $0) }
    }

    private func find() {
        guard !finding else { return }
        finding = true
        message = nil
        codeFocused = false
        let wanted = code
        Task {
            if let host = await finder.find(code: wanted) {
                // The list itself comes from the phone; this is only its address.
                payload = EchoSharePayload(kind: .playlist, name: "", total: 0, tracks: [], host: host)
            } else {
                message = "share_code_not_found"
            }
            finding = false
        }
    }

    private func paste() {
        message = nil
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            message = "share_paste_empty"
            return
        }
        open(text)
    }

    private func open(_ text: String) {
        if let found = EchoShareLink.decode(text: text) {
            payload = found
        } else {
            message = "share_not_a_share"
        }
    }
}

extension EchoSharePayload: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// What was shared, and taking it over.
struct EchoShareImportView: View {
    @State private var receiver: EchoShareReceiver
    @State private var choices: MornyeDownloadRequest?
    @Environment(\.dismiss) private var dismiss

    init(payload: EchoSharePayload) {
        _receiver = State(initialValue: EchoShareReceiver(payload: payload))
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(LocalizedStringKey("share_kind_" + receiver.payload.kind.rawValue))
                        .font(.caption.weight(.bold))
                        .textCase(.uppercase)
                        .foregroundStyle(.tint)
                    Text(receiver.payload.name.isEmpty ? EchoLocalization.string("share_title") : receiver.payload.name)
                        .font(EchoDesign.sectionFont)
                    if let subtitle = receiver.payload.subtitle, !subtitle.isEmpty {
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                    Text(String(format: EchoLocalization.string("fetch_collection_songs_count"), receiver.payload.total))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                connection
            }

            if receiver.phase == .importing || receiver.phase == .choosing || receiver.phase == .done {
                Section {
                    ProgressView(value: receiver.progress)
                    if receiver.phase == .done {
                        Text(String(format: EchoLocalization.string("share_result"), receiver.received, receiver.queued, receiver.failed))
                            .font(.subheadline)
                    }
                }
            }

            Section {
                ForEach(Array(receiver.payload.tracks.enumerated()), id: \.offset) { index, track in
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        stateIcon(receiver.states.indices.contains(index) ? receiver.states[index] : .waiting)
                    }
                }
                if !receiver.payload.isComplete && !receiver.direct {
                    Text(String(format: EchoLocalization.string("share_partial"), receiver.payload.tracks.count, receiver.payload.total))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("share_receive_title")
        .navigationBarTitleDisplayMode(.inline)
        .echoBackground()
        .safeAreaInset(edge: .bottom) {
            if receiver.phase == .ready {
                Button {
                    receiver.start()
                } label: {
                    Text(receiver.payload.kind == .playlist ? "share_add_playlist" : "share_add_library")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .disabled(receiver.payload.tracks.isEmpty)
            } else if receiver.phase == .choosing {
                Button {
                    receiver.downloadRest()
                } label: {
                    Text(String(format: EchoLocalization.string("share_download_rest"), receiver.downloadCount))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            } else if receiver.phase == .done {
                Button {
                    dismiss()
                } label: {
                    Text("action_done").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
        .task {
            receiver.askDownload = { choices = $0 }
            await receiver.connect()
        }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .onDisappear { if receiver.phase == .importing { /* keeps going in the background */ } }
    }

    @ViewBuilder private var connection: some View {
        switch receiver.phase {
        case .connecting:
            Label("share_connecting", systemImage: "wifi")
                .foregroundStyle(.secondary)
        default:
            if receiver.direct {
                Label("share_direct", systemImage: "bolt.horizontal.fill")
                    .foregroundStyle(.green)
            } else {
                Label("share_via_fetch", systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func stateIcon(_ state: EchoShareReceiver.TrackState) -> some View {
        switch state {
        case .inLibrary, .received:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .waiting:
            Image(systemName: "circle").foregroundStyle(.tertiary)
        case .transferring:
            ProgressView().controlSize(.small)
        case .queued:
            Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
        case .needsDownload:
            Image(systemName: "arrow.down.circle.dotted").foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
        }
    }
}

// ============================================================
// MARK: - Scanner
// ============================================================

enum EchoQRScanner {
    @MainActor static var isAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }
}

struct EchoQRScannerScreen: View {
    let found: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            EchoQRScannerView(found: found)
                .ignoresSafeArea()
            HStack {
                Text("share_scan_hint")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect()
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(Text("action_close"))
            }
            .padding()
        }
    }
}

struct EchoQRScannerView: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                guard !done, case .barcode(let barcode) = item, let text = barcode.payloadStringValue,
                      EchoShareLink.decode(text: text) != nil else { continue }
                done = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                found(text)
                return
            }
        }
    }
}
