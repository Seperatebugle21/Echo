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
            } else if !working {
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
            if !store.repositories.isEmpty {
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

    private func repositoryRow(_ repository: SourceRepository) -> some View {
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
            }
            Spacer()
            if store.refreshing.contains(repository.id) {
                ProgressView()
            } else {
                Text(verbatim: "\(repository.manifest.sources.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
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
                    Text(entry.repository.manifest.name)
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
    @State private var results: [SourceTrack] = []
    @State private var loading = false
    @State private var error: String?
    @State private var searched = false
    @State private var resolving: Set<String> = []
    @State private var queued: Set<String> = []

    var body: some View {
        List {
            if loading { ProgressView("catalog_loading") }
            if let error {
                Section {
                    Text(error).foregroundStyle(.secondary)
                    Button("catalog_retry") { Task { await search() } }
                }
            }
            if !results.isEmpty {
                Section("catalog_songs") {
                    ForEach(results) { track in
                        row(track)
                    }
                }
            }
            if results.isEmpty && !loading && error == nil {
                ContentUnavailableView(
                    LocalizedStringKey(searched ? "catalog_no_search_results" : "catalog_search_discover"),
                    systemImage: "magnifyingglass",
                    description: Text(entry.source.description ?? entry.repository.manifest.name))
            }
        }
        .echoBackground()
        .navigationTitle(entry.source.name)
        .searchable(text: $query, prompt: Text("catalog_search_songs_albums"))
        .onSubmit(of: .search) {
            submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { await search() }
        }
        .onChange(of: query) {
            if query.isEmpty { submitted = ""; results = []; searched = false; error = nil }
        }
    }

    private func row(_ track: SourceTrack) -> some View {
        HStack(spacing: 12) {
            CatalogArtwork(url: track.artworkURL, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.headline).lineLimit(1)
                Text(track.artist).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    if let album = track.album { Text(album).lineLimit(1) }
                    if let format = track.format, !format.isEmpty {
                        Text(verbatim: format.uppercased())
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            downloadButton(track)
        }
    }

    @ViewBuilder
    private func downloadButton(_ track: SourceTrack) -> some View {
        if MusicLibraryManager.shared.songMatching(title: track.title, artist: track.artist) != nil {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(Text("catalog_downloaded"))
        } else if queued.contains(track.id) {
            Image(systemName: "clock.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("catalog_queued"))
        } else if resolving.contains(track.id) {
            ProgressView()
        } else {
            Button {
                Task { await download(track) }
            } label: {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("sources_download"))
        }
    }

    private func search() async {
        guard !submitted.isEmpty else { return }
        loading = true
        error = nil
        results = []
        do {
            results = try await SourceRepositoryStore.shared.search(submitted, in: entry)
            searched = true
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    /// Queues the song; when this source also gives audio, Fetch downloads it from here.
    private func download(_ track: SourceTrack) async {
        var chosen = track
        if chosen.audioURL == nil, entry.source.capabilities.contains(.audio), entry.source.resolve != nil {
            resolving.insert(track.id)
            if let resolved = try? await SourceRequester(session: .shared).resolve(track, in: entry) {
                chosen = resolved
            }
            resolving.remove(track.id)
        }
        let item = FetchItem(
            spotifyURL: Self.identity(of: chosen, in: entry),
            title: chosen.title,
            artist: chosen.artist,
            album: chosen.album,
            artworkURL: chosen.artworkURL,
            permissionConfirmed: true
        )
        if entry.source.capabilities.contains(.audio) {
            item.sourceAudioURL = chosen.audioURL
            item.sourceAudioFormat = chosen.format
        }
        FetchManager.shared.addPreparedItem(item)
        queued.insert(track.id)
    }

    private static func identity(of track: SourceTrack, in entry: SourceEntry) -> URL {
        var components = URLComponents()
        components.scheme = "echo-source"
        components.host = entry.source.id.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
        components.path = "/" + track.trackID
        return components.url ?? URL(string: "echo-source://track/\(UUID().uuidString)")!
    }
}
