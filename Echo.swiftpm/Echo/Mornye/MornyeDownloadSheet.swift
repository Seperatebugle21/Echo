import SwiftUI

// ============================================================
// MARK: - Download choices
// ============================================================
//
// Before a download, as in Mornye: which source downloads it and in which
// quality, plus the format Echo saves it in. Mornye's "ask before each
// download" setting decides whether this shows; without it a download uses
// the saved defaults.

/// A song, or a whole album or playlist, waiting for its download choices.
struct MornyeDownloadRequest: Identifiable {

    enum Target {
        case track(MornyeItem)
        case collection(
            tracks: [MornyeItem],
            kind: FetchGroup.Kind,
            key: String,
            asPlaylist: Bool
        )
        /// Songs from elsewhere in Fetch (Spotify, YouTube Music, …) that
        /// Fetch queues itself once the choices are made.
        case fetch(count: Int, perform: @MainActor () async -> Void)
    }

    let id = UUID()
    let target: Target
    let title: String
    let subtitle: String?
    let coverURL: URL?
    /// Told how many songs were queued.
    var onQueued: ((Int) -> Void)? = nil
    /// An album in Echo's library the songs join: the ones Echo already has
    /// right away, the others once their download finishes.
    var destinationAlbum: LibraryAlbumDestination? = nil
    /// Told, before `onQueued`, how many songs Echo already had and added to `destinationAlbum`.
    var onAddedToAlbum: ((Int) -> Void)? = nil

    static func track(_ track: MornyeItem) -> MornyeDownloadRequest {
        MornyeDownloadRequest(
            target: .track(track),
            title: track.title,
            subtitle: track.artist.isEmpty ? nil : track.artist,
            coverURL: track.coverURL
        )
    }

    var tracks: [MornyeItem] {
        switch target {
        case .track(let track): return [track]
        case .collection(let tracks, _, _, _): return tracks
        case .fetch: return []
        }
    }

    var trackCount: Int {
        if case .fetch(let count, _) = target { return count }
        return tracks.count
    }
}

extension EnvironmentValues {
    /// Shows the download choices of the screen this view is in.
    @Entry var mornyeAskDownload: ((MornyeDownloadRequest) -> Void)? = nil
}

extension View {
    /// Lets the download buttons in this screen ask for download choices.
    func mornyeDownloadPrompt() -> some View {
        modifier(MornyeDownloadPromptModifier())
    }
}

private struct MornyeDownloadPromptModifier: ViewModifier {

    @State private var request: MornyeDownloadRequest?

    func body(content: Content) -> some View {
        content
            .environment(\.mornyeAskDownload, { request = $0 })
            .sheet(item: $request) { request in
                MornyeDownloadSheet(request: request)
            }
    }
}

/// The choices made in the download sheet, for the songs Fetch queues
/// while they apply.
enum FetchDownloadChoice {
    @TaskLocal static var current: MornyeDownloadChoice?

    /// Whether Fetch asks for a source, quality and format before a download
    /// that is not from Mornye's own search: when a Mornye source downloads,
    /// unless "Always use my defaults" is on in Fetch's options.
    @MainActor
    static var asks: Bool {
        MornyePresenter.isIncluded && FetchDownloader.current.isMornye && !FetchSettings.shared.alwaysDefault
    }

    /// Downloads with the source, quality and format chosen in Fetch's options.
    @MainActor
    static var usesDefault: Bool {
        MornyePresenter.isIncluded && FetchDownloader.current.isMornye && FetchSettings.shared.alwaysDefault
    }

    /// Runs `perform` after the choices when Fetch asks for them, else right away.
    @MainActor
    static func gate(
        title: String,
        subtitle: String?,
        coverURL: URL?,
        count: Int,
        ask: ((MornyeDownloadRequest) -> Void)?,
        perform: @escaping @MainActor () async -> Void
    ) {
        guard asks, let ask else {
            if usesDefault {
                let choice = FetchSettings.shared.defaultChoice
                Task { await FetchDownloadChoice.$current.withValue(choice) { await perform() } }
            } else {
                Task { await perform() }
            }
            return
        }
        ask(MornyeDownloadRequest(
            target: .fetch(count: count, perform: perform),
            title: title,
            subtitle: subtitle,
            coverURL: coverURL
        ))
    }
}

@MainActor
enum MornyeDownloadStart {

    /// Asks for the choices, unless "Always use my defaults" is on in Fetch's
    /// options: then it queues right away with the choice made there.
    static func start(_ request: MornyeDownloadRequest, ask: ((MornyeDownloadRequest) -> Void)?) {
        let settings = FetchSettings.shared
        if let ask, !settings.alwaysDefault {
            ask(request)
        } else {
            let choice = settings.alwaysDefault ? settings.defaultChoice : .defaults
            Task {
                let queued = await perform(request, choice: choice)
                request.onQueued?(queued)
            }
        }
    }

    /// Queues the request; returns how many songs were queued.
    static func perform(_ request: MornyeDownloadRequest, choice: MornyeDownloadChoice) async -> Int {
        switch request.target {
        case .track(let track):
            return MornyeFetchQueue.download(track, choice: choice) ? 1 : 0
        case .fetch(let count, let perform):
            await FetchDownloadChoice.$current.withValue(choice) { await perform() }
            return count
        case .collection(let tracks, let kind, let key, let asPlaylist):
            let added = request.destinationAlbum.map { MornyeFetchQueue.addExisting(tracks, to: $0) } ?? 0
            let queued = await MornyeFetchQueue.downloadAll(
                tracks,
                title: request.title,
                subtitle: request.subtitle,
                coverURL: request.coverURL,
                kind: kind,
                key: key,
                asPlaylist: asPlaylist,
                destinationAlbum: request.destinationAlbum,
                choice: choice
            )
            request.onAddedToAlbum?(added)
            return queued
        }
    }
}


// ============================================================
// MARK: - Sheet
// ============================================================

struct MornyeDownloadSheet: View {

    let request: MornyeDownloadRequest

    @State private var downloader = MornyeDownloader.shared
    @State private var service = ""
    @State private var format = FetchSettings.shared.format
    @State private var working = false
    @State private var queued = 0
    @Environment(\.dismiss) private var dismiss

    private var services: [MornyeService] { downloader.overview?.downloadServices ?? [] }

    private var current: MornyeService? {
        services.first { $0.id == service } ?? services.first
    }

    /// The id the "Echo" choice uses: Echo downloads itself, as an MP3.
    private static let echoID = "echo"

    private var usesEcho: Bool {
        service == Self.echoID || (services.isEmpty && downloader.overview != nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    header

                    sourceSection
                    if usesEcho {
                        echoQualitySection
                    } else if services.isEmpty {
                        noSource
                    } else {
                        qualitySection
                        formatSection
                    }
                    askSection
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .echoBackground()
            .navigationTitle("mornye_download_options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .tint(.primary)
                    .accessibilityLabel(Text("mornye_close"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.success, trigger: queued)
        .task {
            if downloader.overview == nil { try? await downloader.loadOverview() }
            if service.isEmpty { service = preferredService }
        }
    }

    /// The song's own source when it can download, else Mornye's default.
    private var preferredService: String {
        let own = request.tracks.first?.provider ?? ""
        if services.contains(where: { $0.id == own }) { return own }
        if case .mornye(let chosen) = FetchDownloader.current, services.contains(where: { $0.id == chosen }) {
            return chosen
        }
        return downloader.overview?.downloadService ?? services.first?.id ?? ""
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            FetchCoverView(
                url: request.coverURL,
                symbol: request.trackCount > 1 ? "square.stack.fill" : "music.note",
                size: 60,
                cornerRadius: 12
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(request.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(headerDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .echoCard()
    }

    private var headerDetail: String {
        let count = request.trackCount
        let songs = count > 1 ? String(format: EchoLocalization.string("mornye_track_count"), count) : nil
        return [request.subtitle, songs].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Source

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mornye_source")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    echoChip
                    ForEach(services) { item in
                        let selected = !usesEcho && item.id == current?.id
                        Button {
                            withAnimation(.snappy) { service = item.id }
                        } label: {
                            HStack(spacing: 8) {
                                MornyeIcon(path: item.iconPath, size: 24)
                                Text(item.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.leading, 6)
                            .padding(.trailing, 14)
                            .padding(.vertical, 6)
                            .background(
                                selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().stroke(
                                    selected ? Color.accentColor : Color.primary.opacity(0.07),
                                    lineWidth: selected ? 1.5 : 1
                                )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(1)
            }
        }
    }

    /// Echo itself (yt-dlp), next to Mornye's sources.
    private var echoChip: some View {
        Button {
            withAnimation(.snappy) { service = Self.echoID }
        } label: {
            HStack(spacing: 8) {
                Image("EchoLaunchMark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                    .frame(width: 24, height: 24)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color.primary, in: Circle())
                Text(verbatim: "Echo")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .padding(.vertical, 6)
            .background(
                usesEcho ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.045),
                in: Capsule()
            )
            .overlay {
                Capsule().stroke(
                    usesEcho ? Color.accentColor : Color.primary.opacity(0.07),
                    lineWidth: usesEcho ? 1.5 : 1
                )
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Echo's MP3 qualities

    private var echoQualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mornye_quality")
                .font(.headline)
            VStack(spacing: 0) {
                ForEach(Array(FetchQuality.allCases.reversed().enumerated()), id: \.element.id) { index, quality in
                    if index > 0 {
                        Divider().padding(.leading, 70)
                    }
                    echoQualityRow(quality)
                }
            }
            .echoCard()
            Text("echo_download_footer")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func echoQualityRow(_ quality: FetchQuality) -> some View {
        let isDefault = quality == FetchSettings.shared.quality
        let detail: String = switch quality {
        case .kbps320: "echo_quality_320_detail"
        case .kbps192: "echo_quality_192_detail"
        case .kbps128: "echo_quality_128_detail"
        }
        return Button {
            Task { await startEcho(quality) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 40, height: 40)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: "MP3 · \(quality.title)")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if isDefault {
                            Text("mornye_default")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                    }
                    Text(LocalizedStringKey(detail))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    // MARK: Quality

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mornye_quality")
                .font(.headline)

            VStack(spacing: 0) {
                let qualities = current?.qualities ?? []
                if qualities.isEmpty {
                    qualityRow(nil)
                } else {
                    ForEach(Array(qualities.enumerated()), id: \.element.id) { index, quality in
                        if index > 0 {
                            Divider().padding(.leading, 70)
                        }
                        qualityRow(quality)
                    }
                }
            }
            .echoCard()
            .animation(.snappy, value: current?.id)

            Text("mornye_quality_footer")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func qualityRow(_ quality: MornyeQuality?) -> some View {
        let tint: Color = quality?.id.uppercased().hasPrefix("HI_RES") == true ? .purple
            : quality?.isLossless == true ? .blue : .orange
        let isDefault = quality != nil && quality?.id == downloader.overview?.defaultQuality

        return Button {
            Task { await start(quality) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: quality?.systemImage ?? "arrow.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(quality?.title ?? EchoLocalization.string("mornye_download"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if isDefault {
                            Text("mornye_default")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                    }
                    Text(quality.map { $0.detail ?? "" } ?? EchoLocalization.string("mornye_quality_default_detail"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    // MARK: Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("mornye_save_as")
                .font(.headline)
            Picker("mornye_save_as", selection: $format) {
                ForEach(FetchFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(LocalizedStringKey(format.isLossless ? "mornye_save_as_lossless_footer" : "mornye_save_as_footer"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var askSection: some View {
        Toggle(isOn: Binding(
            get: { !FetchSettings.shared.alwaysDefault },
            set: { FetchSettings.shared.alwaysDefault = !$0 }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("mornye_ask_each_time")
                    .font(.subheadline.weight(.semibold))
                Text("mornye_ask_each_time_detail")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .echoCard()
    }

    private var noSource: some View {
        Label("mornye_no_download_source", systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .echoCard()
    }

    // MARK: Start

    private func startEcho(_ quality: FetchQuality) async {
        guard !working else { return }
        working = true
        let choice = MornyeDownloadChoice(format: .mp3, echoQuality: quality)
        let count = await MornyeDownloadStart.perform(request, choice: choice)
        request.onQueued?(count)
        queued += 1
        dismiss()
    }

    private func start(_ quality: MornyeQuality?) async {
        guard !working else { return }
        working = true
        let choice = MornyeDownloadChoice(service: current?.id, quality: quality?.id, format: format)
        let count = await MornyeDownloadStart.perform(request, choice: choice)
        request.onQueued?(count)
        queued += 1
        dismiss()
    }
}

private extension View {
    /// The rounded card Fetch uses for its sections.
    func echoCard() -> some View {
        background(
            Color.primary.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 23, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }
}


extension FetchSettings {
    /// What "Always use my defaults" downloads with.
    var defaultChoice: MornyeDownloadChoice {
        MornyeDownloadChoice(
            service: defaultService.isEmpty ? nil : defaultService,
            quality: defaultQuality.isEmpty ? nil : defaultQuality,
            format: defaultFormat
        )
    }
}
