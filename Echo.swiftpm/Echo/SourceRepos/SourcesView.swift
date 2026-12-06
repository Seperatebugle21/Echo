import SwiftUI

/// Fetch → Sources: add repositories by URL, turn sources on or off and
/// choose the order they are tried in.
struct SourcesView: View {
    @State private var store = SourceRepositoryStore.shared
    @State private var adding = false
    @State private var newURL = ""
    @State private var working = false
    @State private var message: String?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        List {
            Section {
                Button {
                    newURL = UIPasteboard.general.hasStrings ? (UIPasteboard.general.string ?? "") : ""
                    if !(newURL.lowercased().hasPrefix("http")) { newURL = "" }
                    adding = true
                } label: {
                    Label("sources_add", systemImage: "plus.circle.fill")
                        .font(.headline)
                }
                .disabled(working)
                if working {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("sources_loading").foregroundStyle(.secondary)
                    }
                }
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("sources_add_footer")
            }

            if !store.repositories.isEmpty {
                Section("sources_repositories") {
                    ForEach(store.repositories) { repository in
                        repositoryRow(repository)
                    }
                    .onDelete { offsets in
                        for offset in offsets { store.remove(store.repositories[offset]) }
                    }
                }
            }

            if !store.installed.isEmpty {
                Section {
                    ForEach(store.installed) { item in
                        NavigationLink {
                            ExtensionDetailView(extensionID: item.id)
                        } label: {
                            InstalledExtensionRow(item: item)
                        }
                    }
                    if store.updatesAvailable > 0 {
                        Button {
                            Task { await store.updateAll() }
                        } label: {
                            Label(String(format: String(localized: "extensions_update_all"), store.updatesAvailable),
                                  systemImage: "arrow.down.circle")
                        }
                    }
                } header: {
                    Text("extensions_installed")
                } footer: {
                    Text("extensions_installed_footer")
                }
            }

            if !store.entries.isEmpty {
                Section {
                    ForEach(store.entries) { entry in
                        sourceRow(entry)
                    }
                    .onMove { store.move(from: $0, to: $1) }
                } header: {
                    Text("sources_sources")
                } footer: {
                    Text("sources_order_footer")
                }
            }

            if store.repositories.isEmpty && store.installed.isEmpty && !working {
                Section {
                    ContentUnavailableView(
                        "sources_empty_title",
                        systemImage: "puzzlepiece.extension",
                        description: Text("sources_empty_detail"))
                }
            }
        }
        .echoBackground()
        .navigationTitle("sources_title")
        .environment(\.editMode, $editMode)
        .toolbar {
            if !store.entries.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(LocalizedStringKey(editMode.isEditing ? "action_done" : "sources_reorder")) {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                }
            }
        }
        .refreshable { await store.refreshAll() }
        .alert("sources_add", isPresented: $adding) {
            TextField(String("https://…"), text: $newURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("action_cancel", role: .cancel) {}
            Button("sources_add_confirm") { add(newURL) }
        } message: {
            Text("sources_add_message")
        }
    }

    private func add(_ text: String) {
        working = true
        message = nil
        Task {
            do {
                try await store.add(text)
            } catch {
                message = error.localizedDescription
            }
            working = false
        }
    }

    @ViewBuilder
    private func repositoryRow(_ repository: SourceRepository) -> some View {
        if repository.registryFormat == .extensionRegistry {
            NavigationLink {
                RegistryView(repositoryURL: repository.url)
            } label: {
                repositoryLabel(repository)
            }
            .contextMenu { repositoryMenu(repository) }
        } else {
            repositoryLabel(repository)
                .contextMenu { repositoryMenu(repository) }
        }
    }

    private func repositoryLabel(_ repository: SourceRepository) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .foregroundStyle(.indigo)
                .frame(width: 36, height: 36)
                .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.manifest.name).font(.headline)
                Text(verbatim: repository.url.host ?? repository.url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let author = repository.manifest.author {
                    Text(verbatim: author).font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: repository.registryFormat.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.indigo)
            }
            Spacer()
            if store.refreshing.contains(repository.id) {
                ProgressView()
            } else {
                Text(verbatim: "\(repository.extensions?.count ?? repository.manifest.sources.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func repositoryMenu(_ repository: SourceRepository) -> some View {
        Button {
            Task {
                do { try await store.refresh(repository) } catch { message = error.localizedDescription }
            }
        } label: { Label("sources_refresh", systemImage: "arrow.clockwise") }
        if let homepage = repository.manifest.homepage {
            Link(destination: homepage) { Label("sources_homepage", systemImage: "safari") }
        }
        Button(role: .destructive) { store.remove(repository) } label: {
            Label("sources_remove", systemImage: "trash")
        }
    }

    private func sourceRow(_ entry: SourceEntry) -> some View {
        Toggle(isOn: Binding(get: { store.isEnabled(entry) }, set: { store.setEnabled($0, for: entry) })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.source.name).font(.body.weight(.semibold))
                if let detail = entry.source.description {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    ForEach(entry.source.capabilities, id: \.self) { capability in
                        SourceCapabilityBadge(capability: capability)
                    }
                    Text(entry.installed != nil ? String(localized: "extensions_badge") : entry.repository.manifest.name)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }
}

struct SourceCapabilityBadge: View {
    let capability: SourceDefinition.Capability

    var body: some View {
        Label(LocalizedStringKey("sources_capability_\(capability.rawValue)"), systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var symbol: String {
        switch capability {
        case .search: return "magnifyingglass"
        case .audio: return "waveform"
        case .artwork: return "photo"
        case .lyrics: return "text.quote"
        }
    }

    private var tint: Color {
        switch capability {
        case .search: return .blue
        case .audio: return .orange
        case .artwork: return .pink
        case .lyrics: return .green
        }
    }
}

/// Search one source and download its songs into Echo.
struct SourceSearchView: View {
    let entry: SourceEntry
    @State private var query = ""
    @State private var submitted = ""

    var body: some View {
        List {
            SourceSearchResults(entry: entry, query: submitted)
        }
        .echoBackground()
        .navigationTitle(entry.source.name)
        .searchable(text: $query, prompt: Text("catalog_search_songs_albums"))
        .onSubmit(of: .search) { submitted = query.trimmingCharacters(in: .whitespacesAndNewlines) }
        .onChange(of: query) { if query.isEmpty { submitted = "" } }
    }
}

/// What one source finds for `query`, as list sections.
struct SourceSearchResults: View {
    let entry: SourceEntry
    let query: String
    @State private var results: [SourceTrack] = []
    @State private var loading = false
    @State private var error: String?
    @State private var searched = false
    @State private var resolving: Set<String> = []
    @State private var queued: Set<String> = []
    @State private var retry = 0

    var body: some View {
        Group {
            if loading {
                Section {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .listRowBackground(Color.clear)
                }
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("catalog_retry") { retry += 1 }
                }
            }
            let tracks = results.filter { $0.kind == .track }
            if !tracks.isEmpty {
                Section("catalog_songs") {
                    ForEach(tracks) { track in
                        SourceTrackRow(entry: entry, track: track, resolving: resolving.contains(track.id),
                                       queued: queued.contains(track.id)) {
                            Task { await download(track) }
                        }
                    }
                }
            }
            ForEach([SourceItemKind.album, .artist, .playlist], id: \.self) { kind in
                let items = results.filter { $0.kind == kind }
                if !items.isEmpty, let installed = entry.installed {
                    Section(LocalizedStringKey("extensions_results_\(kind.rawValue)")) {
                        ForEach(items) { item in
                            NavigationLink {
                                SourceCollectionView(entry: entry, installed: installed, item: item)
                            } label: {
                                SourceItemRow(item: item)
                            }
                        }
                    }
                }
            }
            if results.isEmpty && !loading && error == nil {
                ContentUnavailableView(
                    LocalizedStringKey(searched ? "catalog_no_search_results" : "catalog_search_discover"),
                    systemImage: "magnifyingglass",
                    description: Text(entry.source.description ?? entry.repository.manifest.name))
                    .listRowBackground(Color.clear)
            }
        }
        .task(id: "\(query):\(retry)") { await search() }
    }

    private func search() async {
        guard !query.isEmpty else { results = []; searched = false; error = nil; return }
        loading = true
        error = nil
        results = []
        do {
            let found = try await SourceRepositoryStore.shared.search(query, in: entry)
            try Task.checkCancellation()
            results = found
            searched = true
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func download(_ track: SourceTrack) async {
        resolving.insert(track.id)
        await SourceDownload.queue(track, from: entry)
        resolving.remove(track.id)
        queued.insert(track.id)
    }
}

/// Queues a source's song in Fetch.
enum SourceDownload {
    /// When the source also gives audio, Fetch downloads it from there; otherwise Fetch finds the audio itself.
    @MainActor
    static func queue(_ track: SourceTrack, from entry: SourceEntry) async {
        var chosen = track
        // An extension's audio is resolved right before each download attempt instead (links expire).
        let fromExtension = entry.installed != nil && entry.source.capabilities.contains(.audio)
        if chosen.audioURL == nil, entry.source.capabilities.contains(.audio), entry.source.resolve != nil, !fromExtension {
            if let resolved = try? await SourceRequester(session: .shared).resolve(track, in: entry) {
                chosen = resolved
            }
        }
        let item = FetchItem(
            spotifyURL: identity(of: chosen, in: entry),
            title: chosen.title,
            artist: chosen.artist,
            album: chosen.album,
            artworkURL: chosen.artworkURL,
            permissionConfirmed: true
        )
        if fromExtension, let installed = entry.installed {
            item.sourceExtensionID = installed.id
            item.sourceTrackID = chosen.trackID
        } else if entry.source.capabilities.contains(.audio) {
            item.sourceAudioURL = chosen.audioURL
            item.sourceAudioFormat = chosen.format
            item.sourceAudioHeaders = chosen.audioHeaders
        }
        FetchManager.shared.addPreparedItem(item)
    }

    static func identity(of track: SourceTrack, in entry: SourceEntry) -> URL {
        var components = URLComponents()
        components.scheme = "echo-source"
        components.host = entry.source.id.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
        components.path = "/" + track.trackID
        return components.url ?? URL(string: "echo-source://track/\(UUID().uuidString)")!
    }
}
