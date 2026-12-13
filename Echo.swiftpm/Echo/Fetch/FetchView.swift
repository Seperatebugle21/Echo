import SwiftUI
import UIKit

// ============================================================
// MARK: - Fetch
// ============================================================
//
// One search field for every place Fetch can find music, a way to paste a
// link, ideas for what to download, and the downloads. Where search looks
// and which downloader is used are chosen in Options, with every other
// setting.

struct FetchView: View {

    @State private var manager = FetchManager.shared
    @State private var spotify = SpotifyManager.shared
    @State private var sourceStore = SourceRepositoryStore.shared
    @State private var library = MusicLibraryManager.shared
    @State private var mornye = MornyeDownloader.shared
    @State private var explore = FetchExploreStore.shared

    @AppStorage(FetchSearchSource.defaultKey) private var defaultSourceKey = ""
    @AppStorage("fetch.recentSearches") private var recentStorage = ""

    @State private var source: FetchSearchSource = .youtubeMusic
    @State private var sourceChosen = false
    @State private var query = ""
    @State private var submitted = ""
    /// Searches a moment after typing stops, so results come without Return.
    @State private var typingSearch: Task<Void, Never>?

    @State private var link: FetchLinkResult?
    @State private var openingLink = false
    @State private var linkError: String?

    @State private var fetchNavigationID = UUID()
    @State private var showDownloadsSheet = false

    /// The short notice that a newer yt-dlp is available, once per launch of Echo.
    @State private var ytdlp = YTDLPUpdateManager.shared
    @State private var showYTDLPToast = false
    @State private var showOptionsFromToast = false
    @State private var isVisible = false

    private var sources: [FetchSearchSource] {
        // Read so the row follows connections and added sources.
        _ = spotify.isConnected
        _ = sourceStore.entries.count
        _ = mornye.overview?.searchProviders.count
        return FetchSearchSource.available
    }

    private var recent: [String] { recentStorage.split(separator: "\n").map(String.init) }

    var body: some View {

        NavigationStack {

            Group {
                if submitted.isEmpty {
                    home
                } else {
                    results
                }
            }
            .navigationTitle("fetchview_title")
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(format: EchoLocalization.string("fetch_search_prompt_in"), source.name))
            )
            .onSubmit(of: .search) { submit() }
            .onChange(of: query) { _, value in
                searchWhileTyping(value)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        EchoShareReceiveView()
                    } label: {
                        Label("share_receive_title", systemImage: "qrcode.viewfinder")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("fetch-take-over")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        FetchOptionsView()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .tint(.primary)
                    .accessibilityLabel(Text("fetch_options"))
                }
            }
            .mornyeDownloadPrompt()
            .echoBackground()
            .overlay(alignment: .top) {
                if showYTDLPToast { ytdlpToast.transition(.move(edge: .top).combined(with: .opacity)) }
            }
            .navigationDestination(isPresented: $showOptionsFromToast) { FetchOptionsView() }
        }
        .id(fetchNavigationID)
        .onAppear(perform: chooseSource)
        .onAppear { isVisible = true; announceYTDLPUpdateOnce() }
        .onDisappear { isVisible = false; showYTDLPToast = false }
        .onChange(of: defaultSourceKey) { source = .preferred }
        .onChange(of: sources) { source = .preferred }
        .onReceive(NotificationCenter.default.publisher(for: .echoOpenFetchDownloads)) { _ in
            let wasShowingLink = link != nil
            link = nil
            fetchNavigationID = UUID()
            DispatchQueue.main.asyncAfter(deadline: .now() + (wasShowingLink ? 0.45 : 0)) {
                showDownloadsSheet = true
            }
        }
        .fullScreenCover(item: $link) { FetchLinkCover(result: $0) }
        .sheet(isPresented: $showDownloadsSheet) {
            NavigationStack {
                FetchQueueView()
                    .echoBackground()
                    .navigationTitle("fetchview_downloads")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("fetchview_done") { showDownloadsSheet = false }
                                .tint(.primary)
                        }
                    }
            }
        }
        .alert(
            "fetchurlviews_could_not_open_url",
            isPresented: Binding(get: { linkError != nil }, set: { if !$0 { linkError = nil } })
        ) {
            Button("fetchurlviews_ok", role: .cancel) {}
        } message: {
            Text(linkError ?? "")
        }
        .alert(Text("alert_duplicate_title"), isPresented: Bindable(library).showDuplicateAlert) {
            Button(String(localized: "action_skip")) { library.resolveDuplicate(choice: .skip, applyToAll: false) }
            Button(String(localized: "action_replace"), role: .destructive) {
                library.resolveDuplicate(choice: .replace, applyToAll: false)
            }
            Button(String(localized: "action_skip_all")) { library.resolveDuplicate(choice: .skip, applyToAll: true) }
            Button(String(localized: "action_replace_all"), role: .destructive) {
                library.resolveDuplicate(choice: .replace, applyToAll: true)
            }
            Button(String(localized: "action_cancel"), role: .cancel) {}
        } message: {
            Text("alert_duplicate_message \(library.duplicateSongName)")
        }
    }


    // MARK: - yt-dlp update notice

    private var ytdlpToast: some View {
        Button {
            withAnimation(.snappy(duration: 0.25)) { showYTDLPToast = false }
            showOptionsFromToast = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.bounce, options: .nonRepeating, value: showYTDLPToast)
                VStack(alignment: .leading, spacing: 1) {
                    Text("fetch_ytdlp_update_toast").font(.subheadline.weight(.semibold))
                    if let latest = ytdlp.latestVersion {
                        Text("fetch_ytdlp_update_toast_detail \(latest)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Looks for a yt-dlp update the first time Fetch opens after Echo starts,
    /// and shows the notice for a few seconds while Fetch is still on screen.
    private func announceYTDLPUpdateOnce() {
        guard !YTDLPUpdateManager.checkedThisLaunch else { return }
        YTDLPUpdateManager.checkedThisLaunch = true
        Task {
            await ytdlp.refreshIfNeeded()
            guard ytdlp.installedUpdateAvailable, isVisible else { return }
            withAnimation(.spring(duration: 0.4, bounce: 0.25)) { showYTDLPToast = true }
            UIAccessibility.post(notification: .announcement,
                                 argument: EchoLocalization.string("fetch_ytdlp_update_toast"))
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.snappy(duration: 0.3)) { showYTDLPToast = false }
        }
    }

    // MARK: - Home

    private var home: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if MornyePresenter.isIncluded {
                    FetchGreeting(source: explore.feed?.providerName)
                        .echoReveal(0)
                }

                linkCard
                    .echoReveal(1)

                if !recent.isEmpty {
                    recentSearches
                        .echoReveal(2)
                }

                if activeCount > 0 {
                    downloadsSection
                        .echoReveal(3)
                }

                if MornyePresenter.isIncluded {
                    FetchExploreFeed(provider: exploreProvider)
                        .echoReveal(4)
                }

                FetchSuggestionSection()
                    .echoReveal(5)

                FetchSpotifyShelf()
                    .echoReveal(5)

                FetchArtistShelf()
                    .echoReveal(6)

                FetchAlbumShelf()
                    .echoReveal(7)

                if activeCount == 0 {
                    downloadsSection
                        .echoReveal(8)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable {
            await FetchExploreStore.shared.load(provider: exploreProvider, force: true)
        }
    }

    /// The Mornye source Fetch searches in, whose home feed is preferred.
    private var exploreProvider: String? {
        if case .mornye(let id) = source { return id }
        return nil
    }

    // MARK: Link

    private var linkCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "link")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(EchoDesign.onSignal)
                .frame(width: 46, height: 46)
                .background(EchoDesign.signal(.fetch), in: RoundedRectangle(cornerRadius: EchoDesign.cornerRadius(12), style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("fetch_link_title")
                    .font(.headline)
                Text("fetch_link_detail")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            if openingLink {
                ProgressView()
                    .frame(width: 44, height: 34)
            } else {
                PasteButton(payloadType: String.self) { strings in
                    guard let text = strings.first else { return }
                    Task { @MainActor in await open(text) }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
                .tint(.accentColor)
            }
        }
        .padding(16)
        .fetchCard()
        .padding(.horizontal)
    }

    // MARK: Recent searches

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("fetch_recent_searches")
                    .font(.title3.bold())
                Spacer()
                Button("mornye_clear") {
                    withAnimation(.snappy) { recentStorage = "" }
                }
                .font(.subheadline.weight(.semibold))
                .tint(.secondary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(recent, id: \.self) { term in
                        Button {
                            query = term
                            submit()
                        } label: {
                            Label(term, systemImage: "clock.arrow.circlepath")
                                .font(.subheadline)
                                .lineLimit(1)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    // MARK: Downloads

    private var downloadsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("fetchview_downloads")
                    .font(.title3.bold())
                if activeCount > 0 {
                    Text(String(format: EchoLocalization.string("fetchview_active_downloads"), activeCount))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                if !manager.items.isEmpty {
                    NavigationLink {
                        FetchQueueView()
                            .navigationTitle("fetchview_downloads")
                    } label: {
                        Text("fetch_view_all")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding(.horizontal)

            if manager.items.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "arrow.down.circle")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("fetch_downloads_empty")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(18)
                .fetchCard()
                .padding(.horizontal)
            } else {
                VStack(spacing: 0) {
                    if activeCount > 0 {
                        HStack {
                            FetchTimeRemainingLabel(items: manager.items)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    }
                    ForEach(recentItems) { item in
                        FetchItemRow(item: item)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .modifier(FetchDownloadedSongActions(item: item))
                        if item.id != recentItems.last?.id {
                            Divider().padding(.leading, 84)
                        }
                    }
                }
                .padding(.vertical, 4)
                .fetchCard()
                .padding(.horizontal)
            }
        }
    }


    // MARK: - Results

    private var results: some View {
        List {
            FetchSearchResults(source: source, query: submitted)
                .id(source)
        }
        .scrollDismissesKeyboard(.immediately)
        .onDisappear { FetchPreviewPlayer.shared.stop() }
    }


    // MARK: - Actions

    private func chooseSource() {
        guard !sourceChosen else { return }
        sourceChosen = true
        source = .preferred
    }

    private func searchWhileTyping(_ value: String) {
        typingSearch?.cancel()
        let term = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty {
            submitted = ""
            FetchPreviewPlayer.shared.stop()
            return
        }
        guard term.count >= 2, !FetchLinkOpener.isLink(term) else { return }
        typingSearch = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, term != submitted else { return }
            submitted = term
        }
    }

    private func submit() {
        typingSearch?.cancel()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        if FetchLinkOpener.isLink(term) {
            Task { await open(term) }
            return
        }
        submitted = term
        recentStorage = ([term] + recent.filter { $0.caseInsensitiveCompare(term) != .orderedSame })
            .prefix(10).joined(separator: "\n")
    }

    private func open(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !openingLink else { return }
        guard FetchLinkOpener.isLink(trimmed) else {
            linkError = EchoLocalization.string("fetch_link_not_a_link")
            return
        }
        openingLink = true
        defer { openingLink = false }
        do {
            link = try await FetchLinkOpener.open(trimmed)
            if query == trimmed { query = "" }
        } catch {
            linkError = error.localizedDescription
        }
    }


    // MARK: - Values

    /// What is downloading now, then what finished last. Reads only
    /// `activity`, so the page is not redrawn for every progress tick.
    private var recentItems: [FetchItem] {
        let active = manager.items.filter { $0.activity == .active }
        let others = manager.items
            .filter { $0.activity != .active }
            .sorted { ($0.finishedAt ?? $0.addedAt) > ($1.finishedAt ?? $1.addedAt) }
        return Array((active + others).prefix(4))
    }

    private var activeCount: Int {
        manager.items.filter { $0.activity == .active }.count
    }
}

extension View {
    /// The rounded card Fetch uses for its sections.
    func fetchCard() -> some View {
        background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            }
    }
}
