import SwiftUI

/// Bridge: pick songs, albums, artists, playlists and favorites from Echo and
/// put them in the Music app on this iPhone.
struct BridgeView: View {
    @Environment(MusicLibraryManager.self) private var library
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var device = BridgeDevice.shared
    @State private var model = BridgeModel()
    @State private var showingSetup = false

    var body: some View {
        NavigationStack {
            Group {
                if device.hasValidExpectedPairingFile {
                    picker
                } else {
                    BridgeSetupView(device: device)
                }
            }
            .echoBackground()
            .navigationTitle("bridge_title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("action_close"))
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("bridge_title").font(.headline)
                        Text("bridge_subtitle").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if device.hasValidExpectedPairingFile {
                    ToolbarItem(placement: .primaryAction) {
                        BridgeConnectionBadge(device: device) { showingSetup = true }
                    }
                }
            }
        }
        .task(id: library.songs.count + library.playlists.count * 100_003 + library.favoriteSongIDs.count * 7) {
            model.reload(from: library)
        }
        .onAppear { device.beginKeepingConnectionAlive() }
        .onDisappear {
            if !model.isWorking { device.stopKeepingConnectionAlive() }
        }
        .sheet(isPresented: $showingSetup) {
            NavigationStack {
                BridgeSetupView(device: device)
                    .navigationTitle("bridge_setup_title")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("action_done") { showingSetup = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $model.showingTransfer) {
            BridgeTransferSheet(model: model, device: device)
                .environment(library)
                .presentationDetents([.medium, .large])
                .interactiveDismissDisabled(model.isWorking)
        }
    }

    // MARK: - Picker

    private var picker: some View {
        VStack(spacing: 0) {
            BridgeTabBar(selection: $model.tab)
                .padding(.vertical, 8)
            content
        }
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("bridge_search"))
        .safeAreaInset(edge: .bottom) { bottomBar }
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .songs:
            songList(model.visibleSongs, empty: "bridge_empty_songs")
        case .favorites:
            songList(model.visibleFavorites, empty: "bridge_empty_favorites")
        case .albums:
            groupList(model.visibleAlbums, empty: "bridge_empty_albums") { album in
                BridgeGroupRow(title: album.name, subtitle: album.artist, songs: album.songs, model: model, round: false)
            } songs: { $0.songs.map(\.id) }
        case .artists:
            groupList(model.visibleArtists, empty: "bridge_empty_artists") { artist in
                BridgeGroupRow(title: artist.name, subtitle: nil, songs: artist.songs, model: model, round: true)
            } songs: { $0.songs.map(\.id) }
        case .playlists:
            if model.visiblePlaylists.isEmpty {
                emptyState("bridge_empty_playlists")
            } else {
                List(selection: $model.selectedPlaylists) {
                    selectAllHeader
                    ForEach(model.visiblePlaylists) { playlist in
                        BridgePlaylistRow(playlist: playlist, count: model.playlistSongIDs[playlist.id]?.count ?? 0)
                            .tag(playlist.id)
                    }
                }
                .bridgeSelectionList()
            }
        }
    }

    private func songList(_ songs: [Song], empty: LocalizedStringKey) -> some View {
        Group {
            if songs.isEmpty {
                emptyState(empty)
            } else {
                List(selection: $model.selectedSongs) {
                    selectAllHeader
                    ForEach(songs) { song in
                        BridgeSongRow(song: song, isFavorite: model.favoriteIDs.contains(song.id))
                            .tag(song.id)
                    }
                }
                .bridgeSelectionList()
            }
        }
    }

    private func groupList<Item: Identifiable, Row: View>(
        _ items: [Item], empty: LocalizedStringKey,
        @ViewBuilder row: @escaping (Item) -> Row,
        songs: @escaping (Item) -> [UUID]
    ) -> some View where Item.ID: Hashable {
        Group {
            if items.isEmpty {
                emptyState(empty)
            } else {
                List(selection: model.groupSelection(items, songs: songs)) {
                    selectAllHeader
                    ForEach(items) { item in
                        row(item).tag(item.id)
                    }
                }
                .bridgeSelectionList()
            }
        }
    }

    private var selectAllHeader: some View {
        HStack {
            Button {
                withAnimation(.snappy) { model.toggleAllVisible() }
            } label: {
                Label(LocalizedStringKey(model.allVisibleSelected ? "bridge_select_none" : "bridge_select_all"),
                      systemImage: model.allVisibleSelected ? "checklist.unchecked" : "checklist.checked")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderless)
            Spacer()
            Text("bridge_swipe_hint").font(.caption).foregroundStyle(.secondary)
        }
        .selectionDisabled()
        .listRowBackground(Color.clear)
    }

    private func emptyState(_ text: LocalizedStringKey) -> some View {
        ContentUnavailableView {
            Label(text, systemImage: model.tab.symbol)
        } description: {
            if !model.query.isEmpty { Text("bridge_empty_search") }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        let songCount = model.transferSongIDs.count
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bridgeText("bridge_selected_songs", "\(songCount)"))
                    .font(.headline)
                    .contentTransition(.numericText())
                Group {
                    if model.selectedPlaylists.isEmpty {
                        Text("bridge_selected_hint")
                    } else {
                        Text(bridgeText("bridge_selected_playlists", "\(model.selectedPlaylists.count)"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if model.hasSelection {
                Button {
                    withAnimation(.snappy) { model.clearSelection() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(Text("bridge_clear_selection"))
            }
            Button {
                model.phase = .review
                model.showingTransfer = true
            } label: {
                Label("bridge_transfer", systemImage: "arrow.up.forward.app.fill")
                    .font(.headline)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .disabled(!model.hasSelection)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .animation(.snappy, value: songCount)
    }
}

// MARK: - Pieces

private extension View {
    /// A plain list that is always in selection mode, so you can tick rows and
    /// drag over the circles to pick many at once, like in Mail and Files.
    func bridgeSelectionList() -> some View {
        self
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            .scrollDismissesKeyboard(.immediately)
            .contentMargins(.bottom, 12, for: .scrollContent)
    }
}

struct BridgeTabBar: View {
    @Binding var selection: BridgeModel.Tab
    @Namespace private var namespace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(BridgeModel.Tab.allCases) { tab in
                    let selected = tab == selection
                    Button {
                        withAnimation(.snappy) { selection = tab }
                    } label: {
                        Label(tab.title, systemImage: tab.symbol)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background {
                                if selected {
                                    Capsule().fill(Color.accentColor).matchedGeometryEffect(id: "tab", in: namespace)
                                } else {
                                    Capsule().fill(.thinMaterial)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

struct BridgeConnectionBadge: View {
    @ObservedObject var device: BridgeDevice
    let action: () -> Void

    var body: some View {
        let connecting = device.connectionStatus == "Connecting..."
        Button(action: action) {
            HStack(spacing: 6) {
                if connecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .fill(device.heartbeatReady ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                }
                Text(LocalizedStringKey(device.heartbeatReady ? "bridge_connected" : connecting ? "bridge_connecting" : "bridge_not_connected"))
                    .font(.caption.weight(.semibold))
            }
        }
        .accessibilityHint(Text("bridge_connection_hint"))
    }
}

struct BridgeSongRow: View {
    let song: Song
    let isFavorite: Bool

    var body: some View {
        HStack(spacing: 12) {
            SongCoverImage(song: song, pixels: 132, symbolFont: .footnote)
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.body).lineLimit(1)
                Text(song.album.map { "\(song.artist) · \($0)" } ?? song.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isFavorite {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
                    .accessibilityLabel(Text("bridge_tab_favorites"))
            }
        }
        .padding(.vertical, 2)
    }
}

struct BridgeGroupRow: View {
    let title: String
    let subtitle: String?
    let songs: [Song]
    let model: BridgeModel
    let round: Bool

    var body: some View {
        let ids = songs.map(\.id)
        let partly = model.isPartlySelected(ids)
        HStack(spacing: 12) {
            Group {
                if let first = songs.first {
                    SongCoverImage(song: first, pixels: 168, symbolFont: .callout)
                } else {
                    Rectangle().fill(.thinMaterial)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(1)
                HStack(spacing: 4) {
                    if let subtitle, !subtitle.isEmpty { Text(verbatim: "\(subtitle) ·") }
                    Text(bridgeText("bridge_song_count", "\(songs.count)"))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if partly {
                    Text(bridgeText("bridge_partly_selected", "\(ids.filter(model.selectedSongs.contains).count)"))
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(.vertical, 3)
    }
}

struct BridgePlaylistRow: View {
    let playlist: Playlist
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let data = playlist.imageData {
                    CachedSongArtwork(data: data)
                } else {
                    Image(systemName: playlist.smartDefinition == nil ? "music.note.list" : "sparkles")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.accentColor.opacity(0.12))
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.displayName()).font(.body.weight(.medium)).lineLimit(1)
                Text(bridgeText("bridge_song_count", "\(count)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}
