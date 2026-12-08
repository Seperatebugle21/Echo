import SwiftUI

// MARK: - Settings → Apple Watch
//
// What is on the Watch, playlists that stay on it, and removing songs.
// Everything here can also be done on the Watch itself.

struct WatchSettingsView: View {
    @Environment(MusicLibraryManager.self) private var library
    @State private var link = WatchLinkPhone.shared
    @State private var confirmRemoveAll = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "applewatch")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 48, height: 48)
                        .background(.tint.opacity(0.12), in: .rect(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "Apple Watch").font(.headline)
                        Text(statusKey).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                if link.isPaired && !link.isAppInstalled { Text("watch_status_not_installed_detail") }
            }

            if link.isAppInstalled {
                Section("watch_on_watch") {
                    LabeledContent("watch_songs_on_watch") {
                        Text(verbatim: "\(link.watchSongIDs.count) · \(ByteCountFormatter.string(fromByteCount: link.watchBytes, countStyle: .file))")
                    }
                    if link.sendingCount > 0 {
                        HStack {
                            ProgressView()
                            Text(String(format: String(localized: "watch_sending"), link.sendingCount))
                                .foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink("watch_songs_list") { WatchSongsOnWatchView() }
                        .disabled(link.watchSongIDs.isEmpty)
                }

                Section {
                    keepRow(id: WatchLinkPhone.favoritesID, name: String(localized: "contentview_favorites"), symbol: "heart.fill")
                    ForEach(library.playlists) { playlist in
                        keepRow(id: playlist.id, name: playlist.displayName(), symbol: playlist.smartDefinition == nil ? "music.note.list" : "gearshape.fill")
                    }
                } header: {
                    Text("watch_keep_playlists")
                } footer: {
                    Text("watch_keep_playlists_footer")
                }

                if !link.watchSongIDs.isEmpty {
                    Section {
                        Button("watch_remove_all", role: .destructive) { confirmRemoveAll = true }
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: "Apple Watch"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("watch_remove_all", isPresented: $confirmRemoveAll, titleVisibility: .visible) {
            Button("watch_remove_all", role: .destructive) { link.removeAll() }
        }
    }

    private var statusKey: LocalizedStringKey {
        if !link.isPaired { return "watch_status_not_paired" }
        if !link.isAppInstalled { return "watch_status_not_installed" }
        return link.isReachable ? "watch_status_connected" : "watch_status_unreachable"
    }

    private func keepRow(id: UUID, name: String, symbol: String) -> some View {
        Toggle(isOn: Binding(
            get: { link.keptPlaylistIDs.contains(id) },
            set: { keep in
                if keep { link.keptPlaylistIDs.insert(id) } else { link.keptPlaylistIDs.remove(id) }
            }
        )) {
            Label {
                Text(verbatim: name).lineLimit(1)
            } icon: {
                Image(systemName: symbol).foregroundStyle(.tint)
            }
        }
    }
}

/// The songs on the Watch; swipe to remove one.
private struct WatchSongsOnWatchView: View {
    @Environment(MusicLibraryManager.self) private var library
    @State private var link = WatchLinkPhone.shared

    var body: some View {
        let songs = library.songs
            .filter { link.watchSongIDs.contains($0.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        List {
            ForEach(songs) { song in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: song.title).lineLimit(1)
                    Text(verbatim: song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .swipeActions {
                    Button("watch_remove", systemImage: "trash", role: .destructive) { link.remove([song.id]) }
                }
            }
        }
        .navigationTitle("watch_songs_list")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Send to Apple Watch" for menus, shown once Echo is on the Watch.
struct SendToWatchButton: View {
    let songs: () -> [Song]
    @State private var link = WatchLinkPhone.shared

    var body: some View {
        if link.isAppInstalled {
            Button {
                link.send(songs())
            } label: {
                Label("watch_send", systemImage: "applewatch")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
