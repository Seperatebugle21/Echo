import SwiftUI

// ============================================================
// MARK: - Fetch options
// ============================================================
//
// Every Fetch setting in one place: where search starts, Spotify, how
// songs are saved, Mornye's defaults, sources and the download method.

struct FetchOptionsView: View {

    @State private var settings = FetchSettings.shared
    @State private var apify = ApifySettings.shared
    @State private var spotify = SpotifyManager.shared
    @State private var downloader = MornyeDownloader.shared
    @State private var sourceStore = SourceRepositoryStore.shared
    @AppStorage(FetchSearchSource.defaultKey) private var defaultSource = ""
    @AppStorage(FetchDownloader.mornyeKey) private var mornyeService = ""
    @AppStorage(FetchManager.parallelDownloadsKey)
    private var parallelDownloads: Int = FetchManager.defaultParallelDownloads
    @State private var ytdlp = YTDLPUpdateManager.shared

    @State private var usage: ApifyUsageInfo?
    @State private var usageLoading = false
    @State private var usageError: String?
    @State private var confirmDisconnect = false

    var body: some View {
        List {
            searchSection
            downloaderSection
            if MornyePresenter.isIncluded { defaultDownloadSection }
            downloadsSection
            YTDLPUpdateSection(manager: ytdlp)
            spotifySection
            savingSection
            if MornyePresenter.isIncluded { mornyeSection }
            sourcesSection
            if downloaderKey == FetchDownloader.apify.storageKey { apifySection }
        }
        .echoBackground()
        .navigationTitle("fetch_options")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: downloaderKey) { await loadUsage() }
        .task { await ytdlp.refreshIfNeeded() }
        .task {
            if MornyePresenter.isIncluded, downloader.overview == nil { try? await downloader.loadOverview() }
        }
        .confirmationDialog("fetch_spotify_disconnect", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("fetch_spotify_disconnect", role: .destructive) { spotify.disconnect() }
        }
    }

    // MARK: Search

    private var searchSection: some View {
        Section {
            Picker(selection: $defaultSource) {
                Text("fetch_source_automatic").tag("")
                ForEach(searchSources) { source in
                    Text(verbatim: source.name).tag(source.storageKey)
                }
            } label: {
                FetchOptionLabel("fetch_default_source", systemImage: "magnifyingglass", tint: .blue)
            }
            .pickerStyle(.menu)
        } header: {
            Text("fetch_options_search")
        } footer: {
            Text("fetch_default_source_footer")
        }
    }

    private var searchSources: [FetchSearchSource] {
        // Read so the list follows connections, added sources and Mornye.
        _ = spotify.isConnected
        _ = sourceStore.entries.count
        _ = downloader.overview?.searchProviders.count
        return FetchSearchSource.available
    }

    // MARK: Downloader

    private var downloaderKey: String {
        _ = apify.downloadMethod
        _ = mornyeService
        return FetchDownloader.current.storageKey
    }

    private var downloaders: [FetchDownloader] {
        _ = downloader.overview?.downloadServices.count
        var all = FetchDownloader.available
        // Keep a chosen Mornye source listed until Mornye has started.
        let current = FetchDownloader.current
        if !all.contains(current) { all.append(current) }
        return all
    }

    private var downloaderSection: some View {
        Section {
            Picker(selection: Binding(
                get: { downloaderKey },
                set: { key in
                    guard let chosen = FetchDownloader(storageKey: key) else { return }
                    FetchDownloader.current = chosen
                    mornyeService = UserDefaults.standard.string(forKey: FetchDownloader.mornyeKey) ?? ""
                }
            )) {
                let builtIn = downloaders.filter { !$0.isMornye }
                let mornye = downloaders.filter(\.isMornye)
                ForEach(builtIn) { Text(verbatim: $0.name).tag($0.storageKey) }
                if !mornye.isEmpty {
                    Section {
                        ForEach(mornye) { Text(verbatim: $0.name).tag($0.storageKey) }
                    } header: {
                        Text("fetch_downloader_sources")
                    }
                }
            } label: {
                FetchOptionLabel("fetch_downloader", systemImage: "arrow.down.circle", tint: .indigo)
            }
            .pickerStyle(.menu)
        } footer: {
            Text(downloaderFooter)
        }
    }

    private var downloaderFooter: String {
        _ = downloaderKey
        switch FetchDownloader.current {
        case .apify:
            return EchoLocalization.string("fetchview_method_apify_description")
        case .mornye(let id):
            return String(format: EchoLocalization.string("fetch_downloader_mornye_footer"), FetchDownloader.mornye(id).name)
        case .ytdlp:
            return EchoLocalization.string("fetchview_method_ytdlp_description")
        }
    }

    // MARK: Default download

    /// Always download with the chosen source and format, without asking which
    /// source to use for every download (asking is off unless you turn it on).
    private var defaultDownloadSection: some View {
        let overview = downloader.overview
        let services = overview?.downloadServices ?? []
        let alwaysDefault = !(overview?.asksQuality ?? false)
        let service = services.first { $0.id == overview?.downloadService } ?? services.first
        return Section {
            Toggle(isOn: Binding(
                get: { alwaysDefault },
                set: { on in
                    Task {
                        try? await downloader.setAskQuality(!on)
                        if on, let service { useAsDownloader(service.id) }
                    }
                }
            )) {
                FetchOptionLabel("fetch_always_default", detail: "fetch_always_default_detail",
                                 systemImage: "checkmark.seal.fill", tint: .green)
            }
            .disabled(overview == nil)

            if alwaysDefault, overview != nil {
                if services.isEmpty {
                    LabeledContent {
                        Text("mornye_none").foregroundStyle(.secondary)
                    } label: {
                        FetchOptionLabel("fetch_default_download_source", systemImage: "shippingbox.fill", tint: .indigo)
                    }
                } else {
                    Picker(selection: Binding(
                        get: { service?.id ?? "" },
                        // Also makes this source Fetch's downloader, which tells Mornye.
                        set: { id in useAsDownloader(id) }
                    )) {
                        ForEach(services) { Text(verbatim: $0.name).tag($0.id) }
                    } label: {
                        FetchOptionLabel("fetch_default_download_source", systemImage: "shippingbox.fill", tint: .indigo)
                    }
                    .pickerStyle(.menu)

                    if let qualities = service?.qualities, !qualities.isEmpty {
                        Picker(selection: Binding(
                            get: { qualities.contains { $0.id == overview?.defaultQuality } ? overview?.defaultQuality ?? "" : qualities[0].id },
                            set: { id in Task { try? await downloader.setDefaultQuality(id) } }
                        )) {
                            ForEach(qualities) { Text(verbatim: $0.title).tag($0.id) }
                        } label: {
                            FetchOptionLabel("fetch_default_download_format", systemImage: "slider.horizontal.3", tint: .orange)
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
        } header: {
            Text("fetch_default_download")
        } footer: {
            Text(LocalizedStringKey(alwaysDefault ? "fetch_default_download_footer" : "fetch_default_download_ask_footer"))
        }
        .animation(.snappy(duration: 0.25), value: alwaysDefault)
    }

    /// Fetch downloads through this Mornye source from now on.
    private func useAsDownloader(_ id: String) {
        FetchDownloader.current = .mornye(id)
        mornyeService = UserDefaults.standard.string(forKey: FetchDownloader.mornyeKey) ?? ""
    }

    // MARK: Downloads

    private var downloadsSection: some View {
        Section {
            Stepper(value: $parallelDownloads, in: 1...10) {
                HStack {
                    FetchOptionLabel("developerview_parallel_downloads", systemImage: "square.stack.3d.down.right", tint: .blue)
                    Spacer()
                    Text(parallelDownloads, format: .number)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(parallelDownloads)))
                }
            }
            if parallelDownloads != FetchManager.defaultParallelDownloads {
                Button("developerview_reset_default") {
                    withAnimation(.snappy(duration: 0.2)) {
                        parallelDownloads = FetchManager.defaultParallelDownloads
                    }
                }
            }
        } header: {
            Text("fetchview_downloads")
        } footer: {
            Text("developerview_parallel_downloads_detail")
        }
    }

    // MARK: Spotify

    private var spotifySection: some View {
        Section {
            if spotify.isConnected {
                HStack {
                    FetchOptionLabel("fetchview_spotify", systemImage: "music.note", tint: .green)
                    Spacer()
                    Label("fetchview_connected", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                }
                NavigationLink {
                    SpotifyLibraryView()
                } label: {
                    FetchOptionLabel("fetchview_your_library", systemImage: "music.note.list", tint: .green)
                }
                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Text("fetch_spotify_disconnect")
                }
            } else {
                Button {
                    spotify.connect()
                } label: {
                    FetchOptionLabel("fetchview_connect_spotify", systemImage: "person.crop.circle.badge.plus", tint: .green)
                }
                .tint(.primary)
            }
        } header: {
            Text("fetchview_spotify")
        } footer: {
            Text(LocalizedStringKey(spotify.isConnected ? "fetchview_spotify_connected_footer" : "fetchview_connect_spotify_description"))
        }
    }

    // MARK: Saving

    private var savingSection: some View {
        Section {
            Picker(selection: $settings.format) {
                ForEach(FetchFormat.allCases) { Text(verbatim: $0.title).tag($0) }
            } label: {
                FetchOptionLabel("fetchview_format", systemImage: "doc.badge.gearshape", tint: .teal)
            }
            .pickerStyle(.menu)

            Picker(selection: $settings.quality) {
                ForEach(FetchQuality.allCases) { Text($0.title).tag($0) }
            } label: {
                FetchOptionLabel(
                    "fetchview_audio_quality",
                    detail: settings.format.isLossless ? "fetchview_fallback_quality" : nil,
                    systemImage: "waveform",
                    tint: .orange
                )
            }
            .pickerStyle(.menu)

            Toggle(isOn: $settings.embedArtwork) {
                FetchOptionLabel("fetchview_artwork", systemImage: "photo", tint: .pink)
            }

            Toggle(isOn: $settings.bestArtwork) {
                FetchOptionLabel("fetchview_best_artwork", detail: "fetchview_best_artwork_detail",
                                 systemImage: "sparkles.rectangle.stack", tint: .purple)
            }
            .disabled(!settings.embedArtwork)
        } header: {
            Text("fetch_options_saving")
        } footer: {
            Text(LocalizedStringKey(settings.format.isLossless ? "fetchview_output_footer_lossless" : "fetchview_output_footer"))
        }
    }

    // MARK: Mornye

    private var mornyeSection: some View {
        Section {
            NavigationLink {
                MornyeOptionsView()
            } label: {
                HStack {
                    FetchOptionLabel("fetch_mornye_sources", detail: "fetch_mornye_sources_detail",
                                     systemImage: "puzzlepiece.extension.fill", tint: .indigo)
                    if let updates = downloader.overview?.updatesAvailable, updates > 0 {
                        Spacer()
                        Text(verbatim: "\(updates)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.red, in: Capsule())
                    }
                }
            }

            Button {
                MornyePresenter.shared.open()
            } label: {
                HStack {
                    FetchOptionLabel("mornye_open_app", detail: "mornye_open_app_detail",
                                     systemImage: "arrow.up.forward.app.fill", tint: .purple)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
        } header: {
            Text(verbatim: "Mornye")
        } footer: {
            Text("fetch_mornye_footer")
        }
    }

    // MARK: Sources

    private var sourcesSection: some View {
        Section {
            NavigationLink {
                SourcesView()
            } label: {
                HStack {
                    FetchOptionLabel("sources_title", detail: "fetch_sources_detail", systemImage: "plus.app.fill", tint: .teal)
                    Spacer()
                    let count = sourceStore.entries(for: .search).count
                    if count > 0 {
                        Text(verbatim: "\(count)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Apify

    private var apifySection: some View {
        Section {
            NavigationLink {
                ApifyAccountsView()
            } label: {
                HStack {
                    FetchOptionLabel("fetchview_apify_account", systemImage: "person.crop.circle", tint: .indigo)
                    Spacer()
                    Text(apify.activeAccount?.name ?? EchoLocalization.string("fetchview_not_configured"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            usageRow
        } header: {
            Text(verbatim: "Apify")
        }
    }

    @ViewBuilder
    private var usageRow: some View {
        if !apify.isConfigured {
            Label("fetchview_add_apify_account_usage", systemImage: "info.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else if usageLoading {
            HStack(spacing: 10) {
                ProgressView()
                Text("fetchview_loading_usage").foregroundStyle(.secondary)
            }
        } else if let usage {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("fetchview_usage").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: "$%.2f / $%.2f", usage.usedUSD, usage.maxUSD))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: usage.usageFraction).tint(.indigo)
                HStack {
                    Label(String(format: "%.3f CU", usage.actorComputeUnits), systemImage: "cpu")
                    Spacer()
                    Label(String(format: "%.3f GB", usage.externalTransferGB), systemImage: "arrow.up.arrow.down")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } else if let usageError {
            VStack(alignment: .leading, spacing: 6) {
                Label("fetchview_usage_unavailable", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(usageError).font(.caption).foregroundStyle(.secondary)
                Button("fetchview_try_again") { Task { await loadUsage() } }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func loadUsage() async {
        guard FetchDownloader.current == .apify, apify.isConfigured else {
            usage = nil; usageError = nil; usageLoading = false
            return
        }
        usageLoading = true
        usageError = nil
        do {
            usage = try await ApifyUsageAPI.shared.getUsage()
        } catch {
            usage = nil
            usageError = error.localizedDescription
        }
        usageLoading = false
    }
}

/// An option's name with its coloured symbol, as in the rest of Fetch.
struct FetchOptionLabel: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey? = nil
    let systemImage: String
    let tint: Color

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, systemImage: String, tint: Color) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
