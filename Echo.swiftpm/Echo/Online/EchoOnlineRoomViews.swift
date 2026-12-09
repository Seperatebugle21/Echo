import SwiftUI

// ============================================================
// MARK: - Echo Online: live rooms and shared playlists
// ============================================================

struct OnlineRoomView: View {
    @State private var online = EchoOnline.shared
    @State private var message = ""
    @State private var pickSong = false
    @State private var pickQueue = false
    @State private var confirmLeave = false
    @State private var choices: MornyeDownloadRequest?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    private var player: AudioPlayerManager { AudioPlayerManager.shared }

    var body: some View {
        Group {
            if let room = online.room {
                content(room)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .echoBackground()
        .navigationTitle(Text(online.room?.name ?? OL("online_rooms")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmLeave = true } label: { Image(systemName: "rectangle.portrait.and.arrow.right") }
                    .accessibilityLabel(online.isHost ? "online_room_close" : "online_room_leave")
            }
        }
        .confirmationDialog(Text(online.isHost ? "online_room_close" : "online_room_leave"), isPresented: $confirmLeave) {
            Button(online.isHost ? "online_room_close" : "online_room_leave", role: .destructive) {
                Task { await online.leaveRoom(); dismiss() }
            }
        } message: {
            if online.isHost { Text("online_room_close_message") }
        }
        .sheet(isPresented: $pickSong) { OnlineSongPicker(title: "online_room_pick") { online.playInRoom($0) } }
        .sheet(isPresented: $pickQueue) { OnlineSongPicker(title: "online_room_queue_add") { song in Task { await online.queueInRoom(song) } } }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .onChange(of: online.room == nil) { _, gone in if gone { dismiss() } }
    }

    private func content(_ room: OnlineRoomState) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(room)
                    nowPlaying(room)
                    queue(room)
                    chat(room)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: room.messages.last?.id) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            .safeAreaInset(edge: .bottom) { composer }
        }
    }

    private func header(_ room: OnlineRoomState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Label("online_live", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.heavy)).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.red, in: .capsule).foregroundStyle(.white)
                Spacer()
                Button {
                    UIPasteboard.general.string = room.code
                } label: {
                    Label(room.code, systemImage: "number").font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .buttonStyle(.bordered)
                .accessibilityHint(Text("online_copy_code"))
                ShareLink(item: OL("online_room_invite_text", room.name, room.code)) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.bordered)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(room.members) { member in
                        VStack(spacing: 4) {
                            OnlineAvatar(name: member.name, color: member.avatarColor, size: 46, online: true)
                                .overlay(alignment: .topTrailing) {
                                    if member.host == true {
                                        Image(systemName: "crown.fill").font(.system(size: 12)).foregroundStyle(.yellow).offset(x: 4, y: -4)
                                    }
                                }
                            Text(member.name).font(.caption2).lineLimit(1).frame(maxWidth: 60)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 20)
    }

    private func nowPlaying(_ room: OnlineRoomState) -> some View {
        VStack(spacing: 14) {
            OnlineTrackCover(track: room.track, cornerRadius: 22)
                .frame(width: 220, height: 220)
                .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
            VStack(spacing: 4) {
                Text(room.track?.title ?? OL("online_nothing_playing")).font(.title3.weight(.bold)).lineLimit(1)
                if let artist = room.track?.artist { Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            if online.isHost {
                HStack(spacing: 28) {
                    Button { pickSong = true } label: { Image(systemName: "music.note.list").font(.title2) }
                        .accessibilityLabel("online_room_pick")
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 56))
                    }
                    .disabled(player.currentSong == nil)
                    .accessibilityLabel(player.isPlaying ? "home_pause" : "home_play")
                    Button { playNextFromQueue(room) } label: { Image(systemName: "forward.fill").font(.title2) }
                        .disabled(!room.queue.contains { online.localSong(for: $0.track) != nil })
                        .accessibilityLabel("online_room_next")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                Text("online_room_host_footer").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            } else if let missing = online.roomMissingTrack {
                VStack(spacing: 8) {
                    Text("online_room_missing").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        online.download([missing], title: missing.title) { choices = $0 }
                    } label: {
                        Label("fetchurlviews_download", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                Label(room.playing ? "online_room_synced" : "online_room_paused", systemImage: room.playing ? "waveform" : "pause.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(.thinMaterial, in: .rect(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func queue(_ room: OnlineRoomState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HomeSectionTitle(title: "online_room_queue")
                Spacer()
                Button { pickQueue = true } label: { Image(systemName: "plus.circle.fill").font(.title2).symbolRenderingMode(.hierarchical) }
                    .accessibilityLabel("online_room_queue_add")
            }
            if room.queue.isEmpty {
                Text("online_room_queue_empty").font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(room.queue.enumerated()), id: \.offset) { index, item in
                        let track = item.track
                        let local = online.localSong(for: track)
                        HStack(spacing: 12) {
                            OnlineTrackCover(track: track, cornerRadius: 7).frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if let by = item.by, let member = room.members.first(where: { $0.id == by }) {
                                OnlineAvatar(name: member.name, color: member.avatarColor, size: 22)
                            }
                            if online.isHost, let local {
                                Button { online.playInRoom(local) } label: { Image(systemName: "play.fill") }
                                    .buttonStyle(.bordered).controlSize(.small)
                            } else if local == nil {
                                Button { online.download([track], title: track.title) { choices = $0 } } label: { Image(systemName: "arrow.down") }
                                    .buttonStyle(.bordered).controlSize(.small)
                                    .accessibilityLabel("fetchurlviews_download")
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        if index < room.queue.count - 1 { Divider().padding(.leading, 70) }
                    }
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(.horizontal, 20)
    }

    private func chat(_ room: OnlineRoomState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionTitle(title: "online_room_chat")
            if room.messages.isEmpty {
                Text("online_room_chat_empty").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(room.messages) { item in
                let mine = item.userId == online.session?.userID
                HStack(alignment: .bottom, spacing: 8) {
                    if mine { Spacer(minLength: 40) } else { OnlineAvatar(name: item.name, color: item.avatarColor, size: 28) }
                    VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                        if !mine { Text(item.name).font(.caption2.weight(.semibold)).foregroundStyle(OnlinePalette.color(item.avatarColor)) }
                        Text(item.body).font(.subheadline)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(mine ? AnyShapeStyle(Color.accentColor.opacity(0.85)) : AnyShapeStyle(.thinMaterial), in: .rect(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(mine ? .white : .primary)
                    if !mine { Spacer(minLength: 40) }
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField(OL("online_room_message"), text: $message, axis: .vertical)
                .lineLimit(1...4)
                .focused($typing)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .onSubmit(send)
            Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)) }
                .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("online_send")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
    }

    private func send() {
        let text = message
        message = ""
        Task { await online.sendMessage(text) }
    }

    private func playNextFromQueue(_ room: OnlineRoomState) {
        guard let song = room.queue.lazy.compactMap({ online.localSong(for: $0.track) }).first else { return }
        online.playInRoom(song)
    }
}

// MARK: - Shared playlist

struct OnlineSharedPlaylistView: View {
    let shared: OnlineSharedPlaylist
    @State private var online = EchoOnline.shared
    @State private var tracks: [OnlineSharedTrack] = []
    @State private var loaded = false
    @State private var confirmLeave = false
    @State private var choices: MornyeDownloadRequest?
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    private var live: OnlineSharedPlaylist { online.sharedPlaylists.first { $0.id == shared.id } ?? shared }
    private var isOwner: Bool { live.owner == online.session?.userID }
    private var localPlaylist: Playlist? { MusicLibraryManager.shared.playlists.first { $0.onlineID == shared.id } }
    private var missing: [OnlineTrack] { tracks.map(\.track).filter { online.localSong(for: $0) == nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                actions
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if tracks.isEmpty {
                    Text("online_playlist_empty").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
                } else {
                    list
                }
                Button(role: .destructive) { confirmLeave = true } label: {
                    Label(isOwner ? "online_playlist_delete" : "online_playlist_leave", systemImage: isOwner ? "trash" : "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 12)
        }
        .echoBackground()
        .navigationTitle(Text(live.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(online.friends.filter { friend in !live.members.contains { $0.id == friend.id } }) { friend in
                        Button { Task { await online.invite(friend.id, to: shared.id) } } label: { Label(friend.name, systemImage: "person.crop.circle.badge.plus") }
                    }
                    if online.friends.allSatisfy({ friend in live.members.contains { $0.id == friend.id } }) {
                        Text("online_playlist_all_invited")
                    }
                } label: {
                    Image(systemName: "person.crop.circle.badge.plus")
                }
                .accessibilityLabel("online_invite_friend")
            }
        }
        .task { await load() }
        .refreshable {
            await online.syncPlaylists()
            await load()
        }
        .confirmationDialog(Text(isOwner ? "online_playlist_delete" : "online_playlist_leave"), isPresented: $confirmLeave) {
            Button(isOwner ? "online_playlist_delete" : "online_playlist_leave", role: .destructive) {
                Task { await online.leave(live); dismiss() }
            }
        } message: {
            Text(isOwner ? "online_playlist_delete_message" : "online_playlist_leave_message")
        }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
    }

    private func load() async {
        tracks = await online.tracks(of: shared.id)
        loaded = true
    }

    private var header: some View {
        VStack(spacing: 12) {
            let songs = tracks.compactMap { online.localSong(for: $0.track) }
            OnlineCollage(songs: Array(songs.prefix(4)), tint: OnlinePalette.color(live.members.first { $0.id == live.owner }?.avatarColor ?? 5))
                .frame(width: 200, height: 200)
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "person.2.fill").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .padding(7).background(Color.accentColor, in: .circle).offset(x: 6, y: 6)
                }
            Text(live.name).font(.title2.weight(.bold)).multilineTextAlignment(.center)
            Text(OL("online_playlist_by", live.ownerName)).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: -10) {
                ForEach(live.members.prefix(8)) { member in
                    OnlineAvatar(name: member.name, color: member.avatarColor, size: 32)
                        .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 2) }
                }
            }
            Text(OL("online_playlist_meta", tracks.count, live.members.count)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private var actions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if let localPlaylist {
                    Button {
                        let songs = MusicLibraryManager.shared.songs(in: localPlaylist)
                        if let first = songs.first, let url = MusicLibraryManager.shared.getURL(for: first) {
                            AudioPlayerManager.shared.play(song: first, url: url, queue: songs)
                        }
                    } label: {
                        Label("home_play", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button {
                    UIPasteboard.general.string = live.inviteCode
                    copied = true
                } label: {
                    Label(copied ? OL("online_copied") : live.inviteCode, systemImage: copied ? "checkmark" : "number")
                        .font(.body.monospacedDigit()).frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                ShareLink(item: OL("online_playlist_invite_text", live.name, live.inviteCode)) {
                    Image(systemName: "square.and.arrow.up").padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            if !missing.isEmpty {
                Button {
                    online.download(missing, title: live.name, playlistID: localPlaylist?.id) { choices = $0 }
                } label: {
                    Label(OL("online_download_missing", missing.count), systemImage: "arrow.down.circle.fill").frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            if let localPlaylist {
                NavigationLink { PlaylistDetailView(playlist: localPlaylist) } label: {
                    Label("online_playlist_open_library", systemImage: "music.note.list").frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
            Text("online_playlist_sync_footer").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, item in
                let track = item.track
                let local = online.localSong(for: track)
                Button {
                    if !online.play(track) { online.download([track], title: track.title, playlistID: localPlaylist?.id) { choices = $0 } }
                } label: {
                    HStack(spacing: 12) {
                        OnlineTrackCover(track: track, cornerRadius: 7).frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let by = item.addedBy, let member = live.members.first(where: { $0.id == by }) {
                            OnlineAvatar(name: member.name, color: member.avatarColor, size: 22)
                        }
                        Image(systemName: local != nil ? "checkmark.circle.fill" : "arrow.down.circle")
                            .foregroundStyle(local != nil ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if index < tracks.count - 1 { Divider().padding(.leading, 72) }
            }
        }
        .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
    }
}

// MARK: - Sharing a playlist from the library

struct OnlinePlaylistShareSheet: View {
    let playlist: Playlist
    @State private var online = EchoOnline.shared
    @State private var busy = false
    @State private var shared: OnlineSharedPlaylist?
    @State private var invited: Set<UUID> = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if !online.isSignedIn {
                    VStack(spacing: 14) {
                        Image(systemName: "person.2.fill").font(.system(size: 44)).foregroundStyle(.tint)
                        Text("online_share_sign_in").multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    .padding(30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let shared {
                    done(shared)
                } else {
                    choose
                }
            }
            .echoBackground()
            .navigationTitle(Text("online_share_friends"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(shared == nil ? "action_cancel" : "action_done") { dismiss() } }
            }
            .onAppear {
                if let existing = online.sharedPlaylist(for: playlist) { shared = existing }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var choose: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(playlist.displayName()).font(.title3.weight(.bold)).padding(.top, 8)
                if playlist.smartDefinition == nil {
                    option("link", "online_share_this", "online_share_this_detail") { await go(asCopy: false) }
                }
                option("doc.on.doc", "online_share_copy", "online_share_copy_detail") { await go(asCopy: true) }
                if busy { ProgressView().padding() }
                if let error = online.lastError, !busy {
                    Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
            }
            .padding(20)
        }
        .disabled(busy)
    }

    private func option(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(.tint).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
            .foregroundStyle(.primary)
        }
        .buttonStyle(HomePressStyle())
    }

    private func go(asCopy: Bool) async {
        busy = true
        online.lastError = nil
        shared = await online.share(playlist, asCopy: asCopy)
        busy = false
    }

    private func done(_ shared: OnlineSharedPlaylist) -> some View {
        List {
            Section {
                HStack {
                    Label(shared.inviteCode, systemImage: "number").font(.title3.weight(.semibold).monospacedDigit())
                    Spacer()
                    Button { UIPasteboard.general.string = shared.inviteCode } label: { Image(systemName: "doc.on.doc") }
                        .accessibilityLabel("online_copy_code")
                    ShareLink(item: OL("online_playlist_invite_text", shared.name, shared.inviteCode)) { Image(systemName: "square.and.arrow.up") }
                }
                .buttonStyle(.borderless)
            } header: {
                Text("online_invite_code")
            } footer: {
                Text("online_share_done_footer")
            }
            if !online.friends.isEmpty {
                Section("online_invite_friend") {
                    ForEach(online.friends) { friend in
                        let member = invited.contains(friend.id) || shared.members.contains { $0.id == friend.id }
                        HStack(spacing: 12) {
                            OnlineAvatar(name: friend.name, color: friend.avatarColor, size: 36, online: friend.isOnline)
                            Text(friend.name)
                            Spacer()
                            if member {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else {
                                Button("online_invite") {
                                    invited.insert(friend.id)
                                    Task { await online.invite(friend.id, to: shared.id) }
                                }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}

/// The friends button on a playlist: opens the shared playlist, or shares it.
struct OnlinePlaylistButton: View {
    let playlist: Playlist
    @State private var online = EchoOnline.shared
    @State private var sharing = false

    var body: some View {
        if let shared = online.sharedPlaylist(for: playlist) {
            NavigationLink { OnlineSharedPlaylistView(shared: shared) } label: {
                Image(systemName: "person.2.fill").foregroundStyle(.tint)
            }
            .accessibilityLabel("online_shared_with_friends")
        } else if online.isSignedIn {
            Button { sharing = true } label: { Image(systemName: "person.2") }
                .accessibilityLabel("online_share_friends")
                .sheet(isPresented: $sharing) { OnlinePlaylistShareSheet(playlist: playlist) }
        }
    }
}
