import SwiftUI

// ============================================================
// MARK: - Echo Online: the inbox
// ============================================================
//
// Songs, albums, artists and playlists friends send each other.
// They land in the inbox, ready to play or download.

struct OnlineInboxView: View {
    @State private var online = EchoOnline.shared

    var body: some View {
        Group {
            if online.inbox.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray").font(.system(size: 46, weight: .semibold)).foregroundStyle(.tint)
                    Text("online_inbox_empty").font(.headline)
                    Text("online_inbox_empty_detail").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(online.inbox) { item in
                        NavigationLink { OnlineInboxItemView(item: item) } label: { OnlineInboxRow(item: item) }
                            .listRowBackground(Color.clear)
                            .swipeActions {
                                Button(role: .destructive) { Task { await online.delete(item) } } label: { Label("action_delete", systemImage: "trash") }
                            }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .echoBackground()
        .navigationTitle(Text("online_inbox"))
        .task { await online.loadInbox() }
        .refreshable { await online.loadInbox() }
    }
}

struct OnlineInboxRow: View {
    let item: OnlineInboxItem

    var body: some View {
        HStack(spacing: 12) {
            OnlineTrackCover(track: item.tracks.first, cornerRadius: item.kind == "artist" ? 26 : 9, tint: OnlinePalette.color(item.avatarColor))
                .frame(width: 52, height: 52)
                .overlay(alignment: .bottomTrailing) {
                    OnlineAvatar(name: item.senderName, color: item.avatarColor, url: item.avatarUrl, size: 22)
                        .overlay { Circle().strokeBorder(Color(.systemBackground), lineWidth: 1.5) }
                        .offset(x: 5, y: 5)
                }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if !item.seen { Circle().fill(.tint).frame(width: 8, height: 8) }
                    Text(item.title).font(.body.weight(item.seen ? .regular : .semibold)).lineLimit(1)
                }
                Text(OL("online_inbox_from", item.senderName)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let message = item.message, !message.isEmpty {
                    Text("“\(message)”").font(.caption).foregroundStyle(.secondary).italic().lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                Image(systemName: item.symbol).font(.caption).foregroundStyle(.secondary)
                Text(relative(item.createdAt)).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct OnlineInboxItemView: View {
    let item: OnlineInboxItem
    @State private var online = EchoOnline.shared
    @State private var choices: MornyeDownloadRequest?
    @State private var saved = false
    @Environment(\.dismiss) private var dismiss

    private var missing: [OnlineTrack] { item.tracks.filter { online.localSong(for: $0) == nil } }
    private var local: [Song] { item.tracks.compactMap { online.localSong(for: $0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    OnlineTrackCover(track: item.tracks.first, cornerRadius: item.kind == "artist" ? 100 : 22, tint: OnlinePalette.color(item.avatarColor))
                        .frame(width: 190, height: 190)
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                    Label(OL("online_inbox_kind_\(item.kind)"), systemImage: item.symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(item.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    if let subtitle = item.subtitle, !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                    HStack(spacing: 8) {
                        OnlineAvatar(name: item.senderName, color: item.avatarColor, url: item.avatarUrl, size: 26)
                        Text(OL("online_inbox_from", item.senderName)).font(.subheadline)
                        Text("·").foregroundStyle(.tertiary)
                        Text(relative(item.createdAt)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let message = item.message, !message.isEmpty {
                        Text(message).font(.body).padding(.horizontal, 16).padding(.vertical, 10)
                            .background(OnlinePalette.color(item.avatarColor).opacity(0.18), in: .rect(cornerRadius: 16, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if !local.isEmpty {
                            Button {
                                if let first = local.first, let url = MusicLibraryManager.shared.getURL(for: first) {
                                    AudioPlayerManager.shared.play(song: first, url: url, queue: local)
                                }
                            } label: {
                                Label("home_play", systemImage: "play.fill").frame(maxWidth: .infinity).padding(.vertical, 4)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if !missing.isEmpty {
                            Button {
                                online.download(missing, title: item.title) { choices = $0 }
                            } label: {
                                Label(missing.count == item.tracks.count ? OL("fetchurlviews_download") : OL("online_download_missing", missing.count),
                                      systemImage: "arrow.down.circle.fill")
                                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    if item.kind == "playlist" || item.kind == "album", item.tracks.count > 1 {
                        Button {
                            online.saveAsPlaylist(item) { choices = $0 }
                            saved = true
                        } label: {
                            Label(saved ? "online_inbox_saved" : "online_inbox_save_playlist", systemImage: saved ? "checkmark" : "text.badge.plus")
                                .frame(maxWidth: .infinity).padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .disabled(saved)
                    }
                    if missing.isEmpty {
                        Label("online_inbox_all_here", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 20)

                VStack(spacing: 0) {
                    ForEach(Array(item.tracks.enumerated()), id: \.offset) { index, track in
                        let song = online.localSong(for: track)
                        Button {
                            if !online.play(track) { online.download([track], title: track.title) { choices = $0 } }
                        } label: {
                            HStack(spacing: 12) {
                                OnlineTrackCover(track: track, cornerRadius: 7).frame(width: 46, height: 46)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: song != nil ? "checkmark.circle.fill" : "arrow.down.circle")
                                    .foregroundStyle(song != nil ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if index < item.tracks.count - 1 { Divider().padding(.leading, 72) }
                    }
                }
                .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
                .padding(.horizontal, 20)

                Button(role: .destructive) {
                    Task { await online.delete(item); dismiss() }
                } label: {
                    Label("online_inbox_delete", systemImage: "trash").frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 12)
        }
        .echoBackground()
        .navigationTitle(Text(item.title))
        .navigationBarTitleDisplayMode(.inline)
        .task { await online.markSeen(item) }
        .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
    }
}

// MARK: - Sending to friends

struct OnlineSendSheet: View {
    let subject: EchoShareSubject
    @State private var online = EchoOnline.shared
    @State private var selected: Set<UUID> = []
    @State private var message = ""
    @State private var busy = false
    @State private var sent = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @MainActor private static weak var hosted: UIViewController?

    /// Opens the sheet over whatever is on screen, so any song menu can offer it.
    @MainActor static func present(_ subject: EchoShareSubject) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var top = scene.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let controller = UIHostingController(rootView: OnlineSendSheet(subject: subject)
            .environment(MusicLibraryManager.shared)
            .environment(AudioPlayerManager.shared))
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        hosted = controller
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { top.present(controller, animated: true) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !online.isSignedIn {
                    notice(symbol: "person.2.fill", "online_share_sign_in")
                } else if sent {
                    notice(symbol: "paperplane.fill", "online_send_done")
                } else if online.friends.isEmpty {
                    notice(symbol: "person.badge.plus", "online_send_no_friends")
                } else {
                    form
                }
            }
            .echoBackground()
            .navigationTitle(Text("online_send_to_friends"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "action_done" : "action_cancel") { close() } }
                if online.isSignedIn && !sent && !online.friends.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { Task { await send() } } label: {
                            if busy { ProgressView() } else { Text("online_send").bold() }
                        }
                        .disabled(selected.isEmpty || busy)
                    }
                }
            }
            .task { if online.friends.isEmpty { await online.refresh() } }
        }
    }

    private var form: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    let songs = subject.songs
                    Group {
                        if let first = songs.first {
                            SongCoverImage(song: first, pixels: 150)
                        } else {
                            Color.secondary.opacity(0.2)
                        }
                    }
                    .frame(width: 50, height: 50)
                    .clipShape(.rect(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subject.name).font(.headline).lineLimit(1)
                        Text(subject.subtitle ?? OL("online_inbox_kind_\(kindKey)")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if songs.count > 1 { Text("songs_count_format \(songs.count)").font(.caption2).foregroundStyle(.tertiary) }
                    }
                }
                TextField(OL("online_send_message"), text: $message, axis: .vertical).lineLimit(1...3)
            }
            Section {
                ForEach(online.friends) { friend in
                    Button {
                        if selected.contains(friend.id) { selected.remove(friend.id) } else { selected.insert(friend.id) }
                    } label: {
                        HStack(spacing: 12) {
                            OnlineAvatar(name: friend.name, color: friend.avatarColor, url: friend.avatarUrl, size: 38, online: friend.isOnline)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(friend.name).foregroundStyle(.primary)
                                Text("@\(friend.username)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: selected.contains(friend.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(selected.contains(friend.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("online_friends")
            } footer: {
                if failed, let error = online.lastError { Text(error).foregroundStyle(.red) } else { Text("online_send_footer") }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private var kindKey: String {
        switch subject {
        case .playlist: "playlist"
        case .song: "song"
        case .album: "album"
        case .artist: "artist"
        }
    }

    private func notice(symbol: String, _ key: LocalizedStringKey) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44, weight: .semibold)).foregroundStyle(.tint)
                .symbolEffect(.bounce, value: sent)
            Text(key).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func send() async {
        busy = true
        failed = false
        let ok = await online.deliver(subject, to: Array(selected), message: message)
        busy = false
        if ok { withAnimation { sent = true } } else { failed = true }
    }

    private func close() {
        if let hosted = Self.hosted {
            hosted.dismiss(animated: true)
            Self.hosted = nil
        } else {
            dismiss()
        }
    }
}
