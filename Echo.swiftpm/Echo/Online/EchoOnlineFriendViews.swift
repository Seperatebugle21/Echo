import PhotosUI
import SwiftUI

// ============================================================
// MARK: - Echo Online: friends and profiles
// ============================================================

struct OnlineFriendView: View {
    let friend: OnlineFriend
    @State private var online = EchoOnline.shared
    @State private var stats: OnlineStats?
    @State private var days = 7
    @State private var confirmRemove = false
    @State private var choices: MornyeDownloadRequest?
    @Environment(\.dismiss) private var dismiss

    /// The latest copy from the list, so activity updates while the page is open.
    private var live: OnlineFriend { online.friends.first { $0.id == friend.id } ?? friend }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                OnlineProfileHeader(name: live.name, username: live.username, bio: live.bio, color: live.avatarColor, avatarURL: live.avatarUrl, online: live.isOnline)
                if let track = live.track {
                    VStack(alignment: .leading, spacing: 10) {
                        HomeSectionTitle(title: live.isListening ? "online_listening_now" : "online_last_played").padding(.horizontal, 20)
                        OnlineTrackCard(track: track, subtitle: live.isListening ? nil : relative(live.activityAt), live: live.isListening) { choices = $0 }
                            .padding(.horizontal, 20)
                    }
                }
                if !live.pinned.isEmpty {
                    OnlinePinnedSection(tracks: live.pinned) { choices = $0 }
                }
                OnlineStatsSection(stats: stats, days: $days, color: OnlinePalette.color(live.avatarColor)) { choices = $0 }
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("online_remove_friend", systemImage: "person.badge.minus").frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 12)
        }
        .echoBackground()
        .navigationTitle(Text(live.name))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) { stats = await online.stats(for: friend.id, days: days) }
        .refreshable {
            await online.refresh()
            stats = await online.stats(for: friend.id, days: days)
        }
        .confirmationDialog(Text("online_remove_friend"), isPresented: $confirmRemove) {
            Button("online_remove_friend", role: .destructive) { Task { await online.removeFriend(friend.id); dismiss() } }
        } message: {
            Text(OL("online_remove_friend_message", live.name))
        }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
    }
}

struct OnlineProfileHeader: View {
    let name: String
    let username: String
    let bio: String
    let color: Int
    var avatarURL: String? = nil
    var online = false

    var body: some View {
        VStack(spacing: 10) {
            OnlineAvatar(name: name, color: color, url: avatarURL, size: 96, online: online)
                .shadow(color: OnlinePalette.color(color).opacity(0.45), radius: 18, y: 8)
            Text(name).font(.title.weight(.bold))
            Text("@\(username)").font(.subheadline).foregroundStyle(.secondary)
            if !bio.isEmpty {
                Text(bio).font(.subheadline).multilineTextAlignment(.center).padding(.horizontal, 32)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// A friend's song: play it from this library, or download it.
struct OnlineTrackCard: View {
    let track: OnlineTrack
    var subtitle: String?
    var live = false
    var ask: (MornyeDownloadRequest) -> Void

    var body: some View {
        let local = EchoOnline.shared.localSong(for: track)
        HStack(spacing: 14) {
            OnlineTrackCover(track: track, cornerRadius: 12).frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 3) {
                if live {
                    Label("online_live", systemImage: "waveform").font(.caption2.weight(.heavy)).foregroundStyle(.tint)
                        .symbolEffect(.variableColor.iterative)
                }
                Text(track.title).font(.headline).lineLimit(1)
                Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let subtitle, !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer()
            Button {
                if local != nil { _ = EchoOnline.shared.play(track) } else { EchoOnline.shared.download([track], title: track.title, ask: ask) }
            } label: {
                Image(systemName: local != nil ? "play.circle.fill" : "arrow.down.circle.fill").font(.system(size: 34)).symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityLabel(local != nil ? "home_play" : "fetchurlviews_download")
        }
        .padding(12)
        .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
    }
}

struct OnlinePinnedSection: View {
    let tracks: [OnlineTrack]
    var onRemove: ((OnlineTrack) -> Void)?
    var ask: (MornyeDownloadRequest) -> Void

    init(tracks: [OnlineTrack], onRemove: ((OnlineTrack) -> Void)? = nil, ask: @escaping (MornyeDownloadRequest) -> Void) {
        self.tracks = tracks
        self.onRemove = onRemove
        self.ask = ask
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("online_pinned", systemImage: "pin.fill").font(.title2.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(tracks, id: \.key) { track in
                        Button {
                            if !EchoOnline.shared.play(track) { EchoOnline.shared.download([track], title: track.title, ask: ask) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                OnlineTrackCover(track: track, cornerRadius: 14).frame(width: 130, height: 130)
                                Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 130, alignment: .leading)
                            .foregroundStyle(.primary)
                        }
                        .buttonStyle(HomePressStyle())
                        .contextMenu {
                            if let onRemove {
                                Button(role: .destructive) { onRemove(track) } label: { Label("online_unpin", systemImage: "pin.slash") }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct OnlineStatsSection: View {
    let stats: OnlineStats?
    @Binding var days: Int
    var color: Color
    var ask: (MornyeDownloadRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HomeSectionTitle(title: "online_stats")
                Spacer()
                Picker("", selection: $days) {
                    Text("online_week").tag(7)
                    Text("online_month").tag(30)
                    Text("online_year").tag(365)
                }
                .pickerStyle(.menu)
            }
            .padding(.horizontal, 20)
            if let stats {
                HStack(spacing: 12) {
                    tile("\(stats.listens)", "online_stat_listens", "play.fill")
                    tile("\(stats.seconds / 60)", "online_stat_minutes", "clock.fill")
                    tile("\(stats.artists.count)", "online_stat_artists", "music.mic")
                }
                .padding(.horizontal, 20)
                if !stats.days.isEmpty { chart(stats.days) }
                if !stats.artists.isEmpty {
                    card(title: "online_top_artists") {
                        ForEach(Array(stats.artists.prefix(5).enumerated()), id: \.offset) { index, artist in
                            HStack {
                                Text("\(index + 1)").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 22)
                                Text(artist.a).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer()
                                Text(OL("online_plays", artist.n)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !stats.songs.isEmpty {
                    card(title: "online_top_songs") {
                        ForEach(Array(stats.songs.prefix(5).enumerated()), id: \.offset) { index, song in
                            let track = OnlineTrack(title: song.t, artist: song.a, album: song.l, youtubeID: song.y)
                            Button {
                                if !EchoOnline.shared.play(track) { EchoOnline.shared.download([track], title: track.title, ask: ask) }
                            } label: {
                                HStack(spacing: 10) {
                                    OnlineTrackCover(track: track, cornerRadius: 6).frame(width: 38, height: 38)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(song.t).font(.subheadline.weight(.medium)).lineLimit(1)
                                        Text(song.a).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(OL("online_plays", song.n)).font(.caption).foregroundStyle(.secondary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !stats.genres.isEmpty {
                    card(title: "online_top_genres") {
                        HStack { ForEach(stats.genres, id: \.g) { Text($0.g).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 5).background(color.opacity(0.18), in: .capsule) } }
                    }
                }
                if !stats.recent.isEmpty {
                    card(title: "online_recent") {
                        ForEach(Array(stats.recent.prefix(8).enumerated()), id: \.offset) { _, item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.t).font(.subheadline).lineLimit(1)
                                    Text(item.a).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(relative(item.at)).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding()
            }
        }
    }

    private func tile(_ value: String, _ key: LocalizedStringKey, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(color)
            Text(value).font(.title2.weight(.bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(key).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func chart(_ days: [OnlineStats.Day]) -> some View {
        let top = max(1, days.map(\.n).max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("online_last_14_days").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days, id: \.d) { day in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(color.gradient)
                        .frame(height: max(4, 70 * CGFloat(day.n) / CGFloat(top)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 70, alignment: .bottom)
        }
        .padding(14)
        .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func card<Content: View>(title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }
}

// MARK: - Adding friends

struct OnlineAddFriendView: View {
    @State private var online = EchoOnline.shared
    @State private var query = ""
    @State private var results: [OnlineUserResult] = []
    @State private var searching = false

    var body: some View {
        List {
            if let me = online.me {
                Section {
                    HStack(spacing: 12) {
                        OnlineAvatar(name: me.name, color: me.avatarColor, url: me.avatarUrl, size: 40)
                        VStack(alignment: .leading) {
                            Text("online_your_username").font(.caption).foregroundStyle(.secondary)
                            Text("@\(me.username)").font(.headline)
                        }
                        Spacer()
                        ShareLink(item: OL("online_invite_text", me.username)) { Image(systemName: "square.and.arrow.up") }
                    }
                } footer: {
                    Text("online_your_username_footer")
                }
            }
            let incoming = online.requests.filter(\.incoming)
            if !incoming.isEmpty {
                Section("online_requests") {
                    ForEach(incoming) { request in
                        HStack(spacing: 12) {
                            OnlineAvatar(name: request.name, color: request.avatarColor, url: request.avatarUrl, size: 40)
                            VStack(alignment: .leading) {
                                Text(request.name).font(.body.weight(.semibold))
                                Text("@\(request.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { Task { await online.respond(to: request.id, accept: false) } } label: { Image(systemName: "xmark") }
                                .buttonStyle(.bordered).accessibilityLabel("online_decline")
                            Button { Task { await online.respond(to: request.id, accept: true) } } label: { Image(systemName: "checkmark") }
                                .buttonStyle(.borderedProminent).accessibilityLabel("online_accept")
                        }
                    }
                }
            }
            if !results.isEmpty || searching {
                Section("online_search_results") {
                    if searching && results.isEmpty { ProgressView() }
                    ForEach(results) { user in
                        HStack(spacing: 12) {
                            OnlineAvatar(name: user.name, color: user.avatarColor, url: user.avatarUrl, size: 40)
                            VStack(alignment: .leading) {
                                Text(user.name).font(.body.weight(.semibold))
                                Text("@\(user.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            statusButton(user)
                        }
                    }
                }
            }
            let outgoing = online.requests.filter { !$0.incoming }
            if !outgoing.isEmpty {
                Section("online_sent_requests") {
                    ForEach(outgoing) { request in
                        HStack(spacing: 12) {
                            OnlineAvatar(name: request.name, color: request.avatarColor, url: request.avatarUrl, size: 36)
                            Text(request.name)
                            Spacer()
                            Button("action_cancel") { Task { await online.respond(to: request.id, accept: false) } }.font(.caption)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .echoBackground()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("online_search_people"))
        .textInputAutocapitalization(.never)
        .navigationTitle(Text("online_add_friend"))
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            searching = query.count >= 2
            results = await online.search(query)
            searching = false
        }
    }

    @ViewBuilder private func statusButton(_ user: OnlineUserResult) -> some View {
        switch user.status {
        case "friend":
            Label("online_friends_badge", systemImage: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(.green)
        case "sent":
            Text("online_requested").font(.caption).foregroundStyle(.secondary)
        default:
            Button {
                Task {
                    let status = await online.addFriend(user.id)
                    if let i = results.firstIndex(where: { $0.id == user.id }) { results[i].status = status ?? "sent" }
                }
            } label: {
                Text(user.status == "received" ? "online_accept" : "online_add").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }
}

// MARK: - Your profile

struct OnlineProfileEditor: View {
    @State private var online = EchoOnline.shared
    @State private var name = ""
    @State private var bio = ""
    @State private var color = 0
    @State private var share = true
    @State private var stats: OnlineStats?
    @State private var days = 7
    @State private var pickPinned = false
    @State private var confirmSignOut = false
    @State private var choices: MornyeDownloadRequest?
    @State private var photo: PhotosPickerItem?
    @State private var uploadingPhoto = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let me = online.me {
                    OnlineProfileHeader(name: name.isEmpty ? me.username : name, username: me.username, bio: bio, color: color, avatarURL: me.avatarUrl)
                        .overlay(alignment: .top) { if uploadingPhoto { ProgressView().padding(.top, 46) } }
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label(me.avatarUrl == nil ? "online_photo_add" : "online_photo_change", systemImage: "camera.fill")
                        }
                        if me.avatarUrl != nil {
                            Button(role: .destructive) {
                                Task { uploadingPhoto = true; await online.setAvatar(nil); uploadingPhoto = false }
                            } label: { Label("online_photo_remove", systemImage: "trash") }
                        }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(uploadingPhoto)
                    .frame(maxWidth: .infinity)
                }
                VStack(spacing: 0) {
                    HStack {
                        Text("online_display_name").foregroundStyle(.secondary)
                        TextField(online.me?.username ?? "", text: $name).multilineTextAlignment(.trailing)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 48)
                    Divider().padding(.leading, 16)
                    TextField(OL("online_bio"), text: $bio, axis: .vertical).lineLimit(1...3)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    Divider().padding(.leading, 16)
                    HStack(spacing: 10) {
                        ForEach(0..<OnlinePalette.colors.count, id: \.self) { index in
                            Circle().fill(OnlinePalette.colors[index]).frame(width: 28, height: 28)
                                .overlay { if index == color { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white) } }
                                .onTapGesture { color = index }
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                    Divider().padding(.leading, 16)
                    Toggle(isOn: $share) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("online_share_activity")
                            Text("online_share_activity_detail").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("online_pinned", systemImage: "pin.fill").font(.title2.bold())
                        Spacer()
                        Button { pickPinned = true } label: { Image(systemName: "plus.circle.fill").font(.title2).symbolRenderingMode(.hierarchical) }
                            .disabled((online.me?.pinned.count ?? 0) >= 5)
                            .accessibilityLabel("online_pin_song")
                    }
                    .padding(.horizontal, 20)
                    Text("online_pinned_footer").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20)
                }
                if let pinned = online.me?.pinned, !pinned.isEmpty {
                    OnlinePinnedSection(tracks: pinned, onRemove: { track in Task { await online.unpin(track) } }, ask: { choices = $0 })
                        .padding(.top, -14)
                }

                if let id = online.session?.userID {
                    OnlineStatsSection(stats: stats, days: $days, color: OnlinePalette.color(color)) { choices = $0 }
                        .task(id: days) { stats = await online.stats(for: id, days: days) }
                }

                VStack(spacing: 10) {
                    NavigationLink { OnlineServerView() } label: { Label("online_server", systemImage: "server.rack").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button(role: .destructive) { confirmSignOut = true } label: {
                        Label("online_sign_out", systemImage: "rectangle.portrait.and.arrow.right").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    if let email = online.session?.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .echoBackground()
        .navigationTitle(Text("online_profile"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard let me = online.me else { return }
            name = me.displayName
            bio = me.bio
            color = me.avatarColor
            share = me.shareActivity ?? true
        }
        .onDisappear { save() }
        .onChange(of: color) { _, _ in save() }
        .onChange(of: share) { _, _ in save() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                uploadingPhoto = true
                if let data = try? await item.loadTransferable(type: Data.self),
                   let jpeg = OnlineImages.square(data, side: OnlineImages.avatarSide) {
                    await online.setAvatar(jpeg)
                }
                photo = nil
                uploadingPhoto = false
            }
        }
        .sheet(isPresented: $pickPinned) { OnlineSongPicker(title: "online_pin_song") { song in Task { await online.pin(song) } } }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        .confirmationDialog(Text("online_sign_out"), isPresented: $confirmSignOut) {
            Button("online_sign_out", role: .destructive) { online.signOut() }
        }
    }

    private func save() {
        guard let me = online.me else { return }
        guard me.displayName != name || me.bio != bio || me.avatarColor != color || (me.shareActivity ?? true) != share else { return }
        Task { await online.updateProfile(displayName: name, bio: bio, color: color, shareActivity: share) }
    }
}

/// Picks one song from the library.
struct OnlineSongPicker: View {
    let title: LocalizedStringKey
    var onPick: (Song) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            let songs = MusicLibraryManager.shared.songs.filter { $0.podcastEpisodeID == nil }
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            let shown = (q.isEmpty ? songs.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
                                   : songs.filter { "\($0.title) \($0.artist)".lowercased().contains(q) }).prefix(200)
            List(Array(shown)) { song in
                Button {
                    onPick(song)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        SongCoverImage(song: song, pixels: 150).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("action_cancel") { dismiss() } } }
        }
    }
}
