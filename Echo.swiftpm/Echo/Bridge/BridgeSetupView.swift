import SwiftUI
import UniformTypeIdentifiers

/// One-time setup: a pairing file from idevice_pair and LocalDevVPN.
struct BridgeSetupView: View {
    @ObservedObject var device: BridgeDevice
    @State private var importing = false
    @State private var importError: String?

    private static let idevicePairURL = URL(string: "https://github.com/jkcoxson/idevice_pair")!
    private static let localDevVPNURL = URL(string: "https://apps.apple.com/app/id6755608044")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if device.hasValidExpectedPairingFile {
                    connectionCard
                }
                step(1, symbol: "laptopcomputer", title: "bridge_setup_step1_title",
                     detail: bridgeText("bridge_setup_step1_detail", device.expectedPairingFileTitle)) {
                    Link(destination: Self.idevicePairURL) {
                        Label("bridge_setup_open_idevice_pair", systemImage: "arrow.up.right")
                    }
                }
                step(2, symbol: "network.badge.shield.half.filled", title: "bridge_setup_step2_title",
                     detail: bridgeText("bridge_setup_step2_detail")) {
                    Link(destination: Self.localDevVPNURL) {
                        Label("bridge_setup_open_localdevvpn", systemImage: "arrow.up.right")
                    }
                }
                step(3, symbol: "doc.badge.plus", title: "bridge_setup_step3_title",
                     detail: bridgeText("bridge_setup_step3_detail", device.expectedPairingFileTitle)) {
                    Button {
                        importing = true
                    } label: {
                        Label(LocalizedStringKey(device.hasValidExpectedPairingFile ? "bridge_setup_replace_file" : "bridge_setup_import_file"),
                              systemImage: "square.and.arrow.down")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.glassProminent)
                }
                if let importError {
                    Label(importError, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 4)
                }
                Text("bridge_setup_safety")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(20)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList, .xml, .data, .item]) { result in
            switch result {
            case .success(let url):
                do {
                    try device.importPairingFile(from: url)
                    importError = nil
                    device.startHeartbeat(forceReconnect: true)
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "arrow.up.forward.app.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 60, height: 60)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 4) {
                Text("bridge_setup_intro_title").font(.title3.bold())
                Text("bridge_setup_intro_detail").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    private var connectionCard: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(device.heartbeatReady ? Color.green : Color.orange)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(device.heartbeatReady ? "bridge_connected" : "bridge_not_connected"))
                    .font(.headline)
                if !device.heartbeatReady {
                    Text("bridge_not_connected_detail").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("bridge_reconnect") { device.startHeartbeat(forceReconnect: true) }
                .buttonStyle(.glass)
                .disabled(device.connectionStatus == "Connecting...")
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func step<Action: View>(_ number: Int, symbol: String, title: LocalizedStringKey, detail: String,
                                    @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(verbatim: "\(number)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color.accentColor, in: .circle)
                Label(title, systemImage: symbol)
                    .font(.headline)
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

/// Review the selection, start, follow progress and see the result.
struct BridgeTransferSheet: View {
    @Environment(MusicLibraryManager.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: BridgeModel
    @ObservedObject var device: BridgeDevice

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .review: review
                case .working(let message, let fraction): working(message, fraction)
                case .finished: finished
                case .failed(let message): failed(message)
                }
            }
            .animation(.snappy, value: model.phase)
            .navigationTitle("bridge_transfer_title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.isWorking {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("action_close"))
                    }
                }
            }
        }
    }

    private var review: some View {
        Form {
            Section {
                summaryRow("music.note", bridgeText("bridge_selected_songs", "\(model.transferSongIDs.count)"))
                if !model.selectedPlaylists.isEmpty {
                    summaryRow("music.note.list", bridgeText("bridge_selected_playlists", "\(model.selectedPlaylists.count)"))
                }
                if model.includeFavorites && model.transferFavoriteCount > 0 {
                    summaryRow("heart.fill", bridgeText("bridge_summary_favorites", "\(model.transferFavoriteCount)"))
                }
                summaryRow("text.quote", bridgeText("bridge_summary_lyrics"))
            }
            Section {
                Toggle(isOn: $model.useAppleCovers) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("bridge_option_apple_covers")
                        Text("bridge_option_apple_covers_detail").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $model.includeFavorites) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("bridge_option_favorites")
                        Text("bridge_option_favorites_detail").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button {
                    model.start(library: library)
                } label: {
                    Label("bridge_start", systemImage: "arrow.up.forward.app.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .disabled(!device.heartbeatReady)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(LocalizedStringKey(device.heartbeatReady ? "bridge_start_footer" : "bridge_not_connected_detail"))
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func summaryRow(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.accentColor)
        }
    }

    private func working(_ message: String, _ fraction: Double?) -> some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle().stroke(Color.accentColor.opacity(0.15), lineWidth: 10)
                if let fraction {
                    Circle()
                        .trim(from: 0, to: max(0.02, fraction))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.snappy, value: fraction)
                } else {
                    ProgressView().controlSize(.large)
                }
                Image(systemName: "arrow.up.forward.app.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(fraction == nil ? 0 : 1)
            }
            .frame(width: 110, height: 110)
            Text(message)
                .font(.headline)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .lineLimit(3)
            Text("bridge_working_detail")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(28)
    }

    private var finished: some View {
        let result = model.result
        return VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: model.phase)
            Text("bridge_done_title").font(EchoDesign.sectionFont)
            VStack(alignment: .leading, spacing: 8) {
                summaryRow("plus.circle.fill", bridgeText("bridge_done_added", "\(result.added)"))
                if result.alreadyInMusic > 0 {
                    summaryRow("checkmark.circle", bridgeText("bridge_done_existing", "\(result.alreadyInMusic)"))
                }
                if result.playlistsCreated + result.playlistsUpdated > 0 {
                    summaryRow("music.note.list", bridgeText("bridge_done_playlists", "\(result.playlistsCreated + result.playlistsUpdated)"))
                }
                if result.favorites > 0 {
                    summaryRow("heart.fill", bridgeText("bridge_done_favorites", "\(result.favorites)"))
                }
                if !result.skipped.isEmpty {
                    summaryRow("exclamationmark.triangle.fill", bridgeText("bridge_done_skipped", "\(result.skipped.count)"))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            Text("bridge_done_detail")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("action_done").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(24)
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("bridge_failed_title").font(EchoDesign.sectionFont)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            ShareLink(item: BridgeLog.text) {
                Label("bridge_share_log", systemImage: "doc.text")
            }
            Button {
                model.phase = .review
            } label: {
                Text("bridge_try_again").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(24)
    }
}
