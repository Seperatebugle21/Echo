import SwiftUI

/// Settings → Connect to PC.
struct EchoLinkView: View {
    @State private var link = EchoLink.shared
    @State private var hostInput = ""
    @State private var codeInput = ""
    @State private var pairing = false
    @State private var busy = false
    @State private var confirmForget = false

    var body: some View {
        Form {
            if link.isPaired {
                pairedSections
            } else {
                pairingSections
            }
        }
        .navigationTitle("echolink_title")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if hostInput.isEmpty { hostInput = link.pendingHost.isEmpty ? link.host : link.pendingHost }
            if codeInput.isEmpty { codeInput = link.pendingCode }
            if link.isPaired {
                link.startPolling()
                Task { await link.refreshLibrary() }
            }
        }
        .onDisappear { link.stopPolling() }
        .onChange(of: link.isPaired) {
            if link.isPaired {
                link.startPolling()
                Task { await link.refreshLibrary() }
            }
        }
        .alert("echolink_forget_title", isPresented: $confirmForget) {
            Button("action_cancel", role: .cancel) {}
            Button("echolink_forget", role: .destructive) { link.forget() }
        } message: { Text("echolink_forget_detail") }
    }

    // MARK: - Not paired yet

    @ViewBuilder private var pairingSections: some View {
        Section {
            HStack(spacing: 16) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 60, height: 60)
                    .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 4) {
                    Text("echolink_intro_title").font(.title3.bold())
                    Text("echolink_intro_detail").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
            .listRowBackground(Color.clear)
        }
        Section {
            TextField("echolink_address_placeholder", text: $hostInput)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("echolink_code_placeholder", text: $codeInput)
                .keyboardType(.numberPad)
                .font(.title3.monospacedDigit())
            Button {
                pairing = true
                Task {
                    try? await link.pair(host: hostInput, code: codeInput)
                    pairing = false
                }
            } label: {
                HStack {
                    Text("echolink_connect")
                    Spacer()
                    if pairing { ProgressView() }
                }
            }
            .disabled(pairing || hostInput.isEmpty || codeInput.filter(\.isNumber).count != 6)
            if let error = link.errorMessage {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("echolink_pair_header")
        } footer: {
            Text("echolink_pair_footer")
        }
    }

    // MARK: - Paired

    @ViewBuilder private var pairedSections: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.title2)
                    .foregroundStyle(link.reachable ? Color.green : Color.secondary)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: link.pcName).font(.headline)
                    Text(link.reachable ? LocalizedStringKey("echolink_connected") : LocalizedStringKey("echolink_unreachable"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let library = link.library {
                    Text(verbatim: String(format: String(localized: "echolink_pc_songs"), library.songs.count))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        if link.transfer != nil {
            Section { EchoLinkTransferCard() }
        }

        if let message = link.message {
            Section {
                Label { Text(verbatim: message) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    .font(.subheadline)
                    .onTapGesture { link.message = nil }
            }
        }
        if let error = link.errorMessage {
            Section {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    .font(.subheadline)
                    .onTapGesture { link.errorMessage = nil }
            }
        }

        Section {
            EchoLinkMiniRemote()
            NavigationLink {
                EchoLinkRemoteView()
            } label: {
                Label("echolink_remote_open", systemImage: "list.bullet.below.rectangle")
            }
        } header: {
            Text("echolink_remote_header")
        }

        Section {
            Button { Task { busy = true; await link.continueOnPC(); busy = false } } label: {
                Label("echolink_continue_pc", systemImage: "desktopcomputer")
            }
            .disabled(busy || AudioPlayerManager.shared.currentSong == nil)
            Button { Task { busy = true; await link.continueOnPhone(); busy = false } } label: {
                Label("echolink_continue_phone", systemImage: "iphone")
            }
            .disabled(busy || link.player?.hasSong != true)
        } header: {
            Text("echolink_continue_header")
        } footer: {
            Text("echolink_continue_footer")
        }

        Section {
            NavigationLink {
                EchoLinkPCLibraryView()
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("echolink_pc_library")
                        Text("win_link_browse_detail").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "music.note.house") }
            }
            let toPhone = link.missingOnPhone
            let toPC = link.missingOnPC
            Button {
                link.download(toPhone)
            } label: {
                transferLabel("echolink_all_to_phone", count: toPhone.count, symbol: "arrow.down.circle")
            }
            .disabled(link.isTransferring || toPhone.isEmpty)
            Button {
                link.upload(toPC)
            } label: {
                transferLabel("echolink_all_to_pc", count: toPC.count, symbol: "arrow.up.circle")
            }
            .disabled(link.isTransferring || toPC.isEmpty)
        } header: {
            Text("echolink_music_header")
        } footer: {
            Text("echolink_music_footer")
        }

        Section {
            Button { Task { busy = true; await link.sendPlaylistsAndFavorites(); busy = false } } label: {
                Label("echolink_lists_to_pc", systemImage: "arrow.up.right.circle")
            }
            Button { Task { busy = true; await link.receivePlaylistsAndFavorites(); busy = false } } label: {
                Label("echolink_lists_to_phone", systemImage: "arrow.down.left.circle")
            }
        } header: {
            Text("echolink_lists_header")
        } footer: {
            Text("echolink_lists_footer")
        }
        .disabled(busy || link.isTransferring)

        Section {
            Button("echolink_forget", role: .destructive) { confirmForget = true }
        }
    }

    private func transferLabel(_ title: LocalizedStringKey, count: Int, symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

// MARK: - Shared pieces

/// A cover from the PC, or a note when it has none.
struct EchoLinkArtwork: View {
    let url: URL?
    var size: CGFloat = 44
    var corner: CGFloat = 6

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: corner))
    }
}

/// What moves between the iPhone and the PC right now.
struct EchoLinkTransferCard: View {
    @State private var link = EchoLink.shared

    var body: some View {
        if let transfer = link.transfer {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: transfer.toPhone ? "arrow.down.circle.fill" : "arrow.up.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(LocalizedStringKey(transfer.titleKey)).font(.headline)
                    Spacer()
                    Text(verbatim: "\(transfer.done) / \(transfer.total)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(transfer.done), total: Double(max(1, transfer.total)))
                if !transfer.current.isEmpty {
                    Text(verbatim: transfer.current).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Button("echolink_cancel_transfer", role: .destructive) { link.cancelTransfer() }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        }
    }
}

/// The PC's position, moving on between polls.
private func livePosition(_ player: EchoLinkPlayer, since date: Date, now: Date) -> Double {
    let position = (player.position ?? 0) + (player.playing ? now.timeIntervalSince(date) : 0)
    guard let duration = player.duration, duration > 0 else { return max(0, position) }
    return min(max(0, position), duration)
}

private func timeText(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

/// Now playing on the PC, small, in the Connect to PC page.
struct EchoLinkMiniRemote: View {
    @State private var link = EchoLink.shared

    var body: some View {
        if let player = link.player, player.hasSong {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    EchoLinkArtwork(url: player.songId.flatMap { player.artwork != nil ? link.artworkURL(songID: $0, revision: player.artwork) : nil }, size: 54, corner: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: player.title ?? "").font(.headline).lineLimit(1)
                        Text(verbatim: player.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button { link.command("previous") } label: {
                        Image(systemName: "backward.fill").font(.title3).frame(width: 36, height: 44)
                    }
                    .accessibilityLabel(Text("previous_track_action"))
                    Button { link.command("toggle") } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 40, height: 44)
                    }
                    .accessibilityLabel(player.playing ? Text("pause_action") : Text("play_action"))
                    Button { link.command("next") } label: {
                        Image(systemName: "forward.fill").font(.title3).frame(width: 36, height: 44)
                    }
                    .accessibilityLabel(Text("next_track_action"))
                }
                .buttonStyle(.plain)
                if let duration = player.duration, duration > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        ProgressView(value: livePosition(player, since: link.playerDate, now: context.date), total: duration)
                            .tint(.primary)
                    }
                }
            }
            .padding(.vertical, 4)
        } else {
            Label("echolink_nothing_playing", systemImage: "speaker.slash")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Full remote

/// The PC's player and queue: what plays, the controls, and what comes next.
struct EchoLinkRemoteView: View {
    @State private var link = EchoLink.shared
    @State private var scrub: Double?
    @State private var volume: Double = 1
    @State private var editingVolume = false
    @State private var showHistory = false
    @State private var confirmClear = false

    private var player: EchoLinkPlayer? { link.player }
    private var upNext: [EchoLinkQueueItem] { Array((player?.queue ?? []).dropFirst()) }
    private var start: Int { player?.queueStart ?? 0 }

    var body: some View {
        List {
            Section {
                nowPlaying
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if player?.hasSong == true {
                Section {
                    if upNext.isEmpty {
                        Text("win_link_queue_empty").foregroundStyle(.secondary)
                    }
                    ForEach(Array(upNext.enumerated()), id: \.offset) { offset, item in
                        queueRow(item, absolute: start + 1 + offset, offset: offset)
                    }
                    .onMove(perform: move)
                    .onDelete { offsets in
                        for offset in offsets.sorted(by: >) where upNext.indices.contains(offset) {
                            remove(upNext[offset], absolute: start + 1 + offset)
                        }
                    }
                } header: {
                    HStack {
                        Text("win_link_up_next")
                        Spacer()
                        if !upNext.isEmpty {
                            Button("echolink_clear_up_next") { confirmClear = true }
                                .font(.caption.weight(.semibold))
                                .textCase(nil)
                        }
                    }
                }

                let history = player?.history ?? []
                if !history.isEmpty {
                    Section {
                        Button(showHistory ? LocalizedStringKey("echolink_hide_played") : LocalizedStringKey("echolink_show_played")) {
                            withAnimation { showHistory.toggle() }
                        }
                        if showHistory {
                            ForEach(Array(history.enumerated().reversed()), id: \.offset) { offset, item in
                                Button {
                                    link.queueCommand("jump", index: start - history.count + offset, songID: item.id)
                                } label: { itemLabel(item, dimmed: true) }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("win_link_played")
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { backdrop }
        .navigationTitle("echolink_now_on_pc")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !upNext.isEmpty { EditButton() }
        }
        .onAppear {
            link.startPolling()
            if let value = player?.volume { volume = value }
        }
        .onDisappear { link.stopPolling() }
        .onChange(of: player?.volume) { if !editingVolume, let value = player?.volume { volume = value } }
        .confirmationDialog("echolink_clear_up_next", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("echolink_clear_up_next", role: .destructive) {
                link.command("clearUpNext")
                if var p = link.player, let first = p.queue?.first {
                    p.queue = [first]
                    link.player = p
                }
            }
            Button("action_cancel", role: .cancel) {}
        }
    }

    // MARK: Now playing

    private var coverURL: URL? {
        guard let player, let id = player.songId, player.artwork != nil else { return nil }
        return link.artworkURL(songID: id, revision: player.artwork, large: true)
    }

    @ViewBuilder private var backdrop: some View {
        ZStack {
            Color(.systemGroupedBackground)
            if let coverURL {
                AsyncImage(url: coverURL) { image in
                    image.resizable().scaledToFill()
                        .blur(radius: 60)
                        .opacity(0.45)
                } placeholder: { Color.clear }
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder private var nowPlaying: some View {
        if let player, player.hasSong {
            VStack(spacing: 18) {
                EchoLinkArtwork(url: coverURL, size: 250, corner: 18)
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                    .frame(maxWidth: .infinity)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: player.title ?? "").font(.title3.bold()).lineLimit(2)
                        Text(verbatim: [player.artist, player.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button {
                        var extra: [String: Any] = ["on": !(player.favorite ?? false)]
                        if let id = player.songId { extra["id"] = id }
                        link.command("favorite", extra: extra)
                    } label: {
                        Image(systemName: player.favorite == true ? "heart.fill" : "heart")
                            .font(.title2)
                            .foregroundStyle(player.favorite == true ? Color.pink : Color.primary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(player.favorite == true ? Text("songsview_remove_favorite") : Text("songsview_add_favorite"))
                }

                if let duration = player.duration, duration > 0 {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        let live = scrub ?? livePosition(player, since: link.playerDate, now: context.date)
                        VStack(spacing: 2) {
                            Slider(value: Binding(get: { live }, set: { scrub = $0 }), in: 0...duration) { editing in
                                if !editing, let target = scrub {
                                    link.command("seek", value: target)
                                    scrub = nil
                                }
                            }
                            .tint(.primary)
                            .accessibilityLabel(Text("win_link_position"))
                            HStack {
                                Text(verbatim: timeText(live))
                                Spacer()
                                Text(verbatim: "-" + timeText(max(0, duration - live)))
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack {
                    control(player.shuffle == true ? "shuffle.circle.fill" : "shuffle", label: "shuffle_action", active: player.shuffle == true) { link.command("shuffle") }
                    Spacer()
                    control("backward.fill", label: "previous_track_action", size: 26) { link.command("previous") }
                    Spacer()
                    control(player.playing ? "pause.circle.fill" : "play.circle.fill", label: player.playing ? "pause_action" : "play_action", size: 58) { link.command("toggle") }
                    Spacer()
                    control("forward.fill", label: "next_track_action", size: 26) { link.command("next") }
                    Spacer()
                    control(player.`repeat` == "one" ? "repeat.1" : "repeat", label: "repeat_action", active: player.`repeat` == "one" || player.`repeat` == "all") { link.command("repeat") }
                }
                .buttonStyle(.plain)

                if player.canVolume != false {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $volume, in: 0...1) { editing in
                            editingVolume = editing
                            if !editing { link.command("volume", value: volume) }
                        }
                        .tint(.primary)
                        .accessibilityLabel(Text("win_link_volume"))
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                    .font(.footnote)
                }
            }
            .padding(.vertical, 8)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("echolink_nothing_playing").foregroundStyle(.secondary)
                NavigationLink { EchoLinkPCLibraryView() } label: {
                    Label("echolink_pc_library", systemImage: "music.note.house")
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }

    private func control(_ symbol: String, label: LocalizedStringKey, size: CGFloat = 22, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: max(44, size + 8), height: max(44, size + 8))
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    // MARK: Queue

    private func itemLabel(_ item: EchoLinkQueueItem, dimmed: Bool = false) -> some View {
        HStack(spacing: 12) {
            EchoLinkArtwork(url: item.artwork != nil ? link.artworkURL(songID: item.id, revision: item.artwork) : nil, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title).lineLimit(1)
                Text(verbatim: item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let duration = item.duration, duration > 0 {
                Text(verbatim: timeText(duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .opacity(dimmed ? 0.65 : 1)
        .contentShape(Rectangle())
    }

    private func queueRow(_ item: EchoLinkQueueItem, absolute: Int, offset: Int) -> some View {
        Button {
            link.queueCommand("jump", index: absolute, songID: item.id)
        } label: { itemLabel(item) }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { remove(item, absolute: absolute) } label: {
                Label("action_remove", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading) {
            if offset > 0 {
                Button { moveTo(item, absolute: absolute, to: start + 1) } label: {
                    Label("win_link_move_to_next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                .tint(.accentColor)
            }
        }
        .contextMenu {
            Button { link.queueCommand("jump", index: absolute, songID: item.id) } label: {
                Label("win_link_play_from_here", systemImage: "play.fill")
            }
            if offset > 0 {
                Button { moveTo(item, absolute: absolute, to: start + 1) } label: {
                    Label("win_link_move_to_next", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button { moveTo(item, absolute: absolute, to: absolute - 1) } label: {
                    Label("win_link_move_up", systemImage: "chevron.up")
                }
            }
            if offset < upNext.count - 1 {
                Button { moveTo(item, absolute: absolute, to: absolute + 1) } label: {
                    Label("win_link_move_down", systemImage: "chevron.down")
                }
                Button { moveTo(item, absolute: absolute, to: start + upNext.count) } label: {
                    Label("win_link_move_to_end", systemImage: "text.line.last.and.arrowtriangle.forward")
                }
            }
            Divider()
            Button(role: .destructive) { remove(item, absolute: absolute) } label: {
                Label("action_remove", systemImage: "trash")
            }
        }
    }

    /// Changes the queue here at once; the PC's answer follows with the next poll.
    private func editQueue(_ change: (inout [EchoLinkQueueItem]) -> Void) {
        guard var p = link.player, let queue = p.queue, !queue.isEmpty else { return }
        var rest = Array(queue.dropFirst())
        change(&rest)
        p.queue = [queue[0]] + rest
        p.queueTotal = p.queueTotal.map { $0 - (queue.count - 1 - rest.count) }
        link.player = p
    }

    private func remove(_ item: EchoLinkQueueItem, absolute: Int) {
        link.queueCommand("removeFromQueue", index: absolute, songID: item.id)
        let offset = absolute - start - 1
        editQueue { rest in if rest.indices.contains(offset) { rest.remove(at: offset) } }
    }

    private func moveTo(_ item: EchoLinkQueueItem, absolute: Int, to target: Int) {
        let to = max(start + 1, min(start + upNext.count, target))
        guard to != absolute else { return }
        link.queueCommand("moveInQueue", index: absolute, songID: item.id, to: to)
        let from = absolute - start - 1, destination = to - start - 1
        editQueue { rest in
            guard rest.indices.contains(from) else { return }
            let moved = rest.remove(at: from)
            rest.insert(moved, at: min(max(0, destination), rest.count))
        }
    }

    private func move(_ source: IndexSet, _ destination: Int) {
        guard let from = source.first, upNext.indices.contains(from) else { return }
        let final = destination > from ? destination - 1 : destination
        moveTo(upNext[from], absolute: start + 1 + from, to: start + 1 + final)
    }
}

// MARK: - Library

/// The PC's songs, albums and playlists, and what this iPhone can send to it.
struct EchoLinkPCLibraryView: View {
    enum Tab: Hashable { case songs, albums, playlists, phone }

    @State private var link = EchoLink.shared
    @State private var tab = Tab.songs
    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var phoneSelection: Set<UUID> = []

    var body: some View {
        List {
            Section {
                Picker(selection: $tab) {
                    Text("tab_songs").tag(Tab.songs)
                    Text("bridge_tab_albums").tag(Tab.albums)
                    Text("tab_playlists").tag(Tab.playlists)
                    Text("win_link_tab_this_phone").tag(Tab.phone)
                } label: { EmptyView() }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if link.transfer != nil {
                Section { EchoLinkTransferCard() }
            }
            switch tab {
            case .songs: songsSection
            case .albums: albumsSection
            case .playlists: playlistsSection
            case .phone: phoneSections
            }
        }
        .searchable(text: $query, prompt: Text("win_link_search"))
        .navigationTitle("echolink_pc_library")
        .toolbar { toolbar }
        .overlay {
            if link.library == nil { ProgressView() }
        }
        .refreshable { await link.refreshLibrary() }
        .task { await link.refreshLibrary() }
    }

    // MARK: Songs

    private func matches(_ text: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private var songs: [EchoLinkPCSong] {
        (link.library?.songs ?? []).filter { matches("\($0.title) \($0.artist) \($0.album ?? "")") }
    }

    @ViewBuilder private var songsSection: some View {
        let list = songs
        Section {
            if list.isEmpty && link.library != nil {
                Text("win_link_library_empty").foregroundStyle(.secondary)
            }
            ForEach(list.prefix(1500)) { song in
                EchoLinkPCSongRow(song: song, list: list, selected: selection.contains(song.id)) {
                    if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
                }
            }
        } header: {
            if !list.isEmpty {
                Text(verbatim: String(format: String(localized: "win_link_count"), list.count))
            }
        }
    }

    // MARK: Albums

    private var albums: [EchoLinkPCAlbum] {
        var groups: [String: [EchoLinkPCSong]] = [:]
        var order: [String] = []
        for song in link.library?.songs ?? [] {
            guard let album = song.album, !album.isEmpty else { continue }
            let artist = song.albumArtist ?? song.artist
            let key = "\(album.lowercased())|\(artist.lowercased())"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(song)
        }
        return order.compactMap { key in
            guard let songs = groups[key], let first = songs.first else { return nil }
            let sorted = songs.sorted { ($0.discNumber ?? 1, $0.trackNumber ?? 0, $0.title) < ($1.discNumber ?? 1, $1.trackNumber ?? 0, $1.title) }
            return EchoLinkPCAlbum(id: key, name: first.album ?? "", artist: first.albumArtist ?? first.artist, songs: sorted)
        }
        .filter { matches("\($0.name) \($0.artist)") }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder private var albumsSection: some View {
        let list = albums
        Section {
            if list.isEmpty && link.library != nil {
                Text("win_link_library_empty").foregroundStyle(.secondary)
            }
            ForEach(list) { album in
                NavigationLink {
                    EchoLinkPCSongsView(title: album.name, subtitle: album.artist, songs: album.songs)
                } label: {
                    HStack(spacing: 12) {
                        EchoLinkArtwork(url: album.songs.first(where: \.hasArtwork).flatMap { link.artworkURL(songID: $0.id, revision: $0.artwork) }, size: 52, corner: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: album.name).lineLimit(1)
                            Text(verbatim: album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        let missing = album.songs.filter { link.localSong(for: $0) == nil }.count
                        if missing == 0 {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                .accessibilityLabel(Text("echolink_on_phone"))
                        }
                    }
                }
                .contextMenu { EchoLinkPCSongsMenu(songs: album.songs) }
            }
        }
    }

    // MARK: Playlists

    @ViewBuilder private var playlistsSection: some View {
        let byID = Dictionary((link.library?.songs ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lists = (link.library?.playlists ?? []).filter { matches($0.name) }
        Section {
            if lists.isEmpty && link.library != nil {
                Text("win_link_no_playlists").foregroundStyle(.secondary)
            }
            ForEach(lists) { playlist in
                let songs = playlist.songIds.compactMap { byID[$0] }
                NavigationLink {
                    EchoLinkPCSongsView(title: playlist.name, subtitle: nil, songs: songs, playlist: playlist)
                } label: {
                    HStack(spacing: 12) {
                        EchoLinkArtwork(url: songs.first(where: \.hasArtwork).flatMap { link.artworkURL(songID: $0.id, revision: $0.artwork) }, size: 52, corner: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: playlist.name).lineLimit(1)
                            Text(verbatim: String(format: String(localized: "win_link_count"), songs.count))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions(edge: .leading) {
                    Button { link.playPlaylist(onPC: playlist) } label: { Label("win_link_play_on_pc", systemImage: "play.fill") }
                        .tint(.accentColor)
                }
                .swipeActions(edge: .trailing) {
                    Button { Task { await link.receivePlaylist(playlist) } } label: { Label("echolink_get_on_phone", systemImage: "arrow.down.circle") }
                        .tint(.green)
                }
                .contextMenu { EchoLinkPCPlaylistMenu(playlist: playlist) }
            }
        } footer: {
            Text("win_link_lists_pc_android_footer")
        }
    }

    // MARK: This iPhone

    @ViewBuilder private var phoneSections: some View {
        let library = MusicLibraryManager.shared
        let playlists = library.playlists.filter { $0.smartDefinition == nil && matches($0.displayName()) }
        Section {
            if playlists.isEmpty {
                Text("win_link_no_playlists").foregroundStyle(.secondary)
            }
            ForEach(playlists) { playlist in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: playlist.displayName()).lineLimit(1)
                        Text(verbatim: String(format: String(localized: "win_link_count"), playlist.songIDs.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("win_link_send") { Task { await link.sendPlaylist(playlist) } }
                        .buttonStyle(.bordered)
                        .disabled(link.isTransferring)
                }
            }
        } header: {
            Text("win_link_lists_here")
        } footer: {
            Text("win_link_lists_phone_android_footer")
        }

        let missing = link.missingOnPC.filter { matches("\($0.title) \($0.artist) \($0.album ?? "")") }
        Section {
            if missing.isEmpty {
                Text("echolink_all_on_pc").foregroundStyle(.secondary)
            }
            ForEach(missing.prefix(1500)) { song in
                Button {
                    if phoneSelection.contains(song.id) { phoneSelection.remove(song.id) } else { phoneSelection.insert(song.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: phoneSelection.contains(song.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(phoneSelection.contains(song.id) ? Color.accentColor : Color.secondary)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: song.title).lineLimit(1)
                            Text(verbatim: song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading) {
                    Button { link.upload([song]) } label: { Label("win_link_send_to_pc", systemImage: "arrow.up.circle") }
                        .tint(.accentColor)
                }
            }
        } header: {
            Text("echolink_not_on_pc_header")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            switch tab {
            case .songs:
                Menu {
                    Button {
                        link.download((link.library?.songs ?? []).filter { selection.contains($0.id) })
                        selection.removeAll()
                    } label: {
                        Label("echolink_download_selected", systemImage: "arrow.down.circle")
                    }
                    .disabled(selection.isEmpty || link.isTransferring)
                    Button {
                        let chosen = (link.library?.songs ?? []).filter { selection.contains($0.id) }
                        link.play(onPC: chosen, startingAt: 0)
                    } label: { Label("win_link_play_on_pc", systemImage: "play.fill") }
                    .disabled(selection.isEmpty)
                    Button {
                        link.addToQueue(onPC: (link.library?.songs ?? []).filter { selection.contains($0.id) })
                    } label: { Label("action_add_to_queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
                    .disabled(selection.isEmpty)
                    Divider()
                    Button {
                        selection = Set(songs.filter { link.localSong(for: $0) == nil && $0.available }.map(\.id))
                    } label: { Label("win_link_select_missing", systemImage: "checklist") }
                    Button { selection.removeAll() } label: { Label("win_link_select_none", systemImage: "xmark.circle") }
                        .disabled(selection.isEmpty)
                } label: {
                    if selection.isEmpty {
                        Image(systemName: "ellipsis.circle")
                    } else {
                        Text(verbatim: String(format: String(localized: "win_link_selected"), selection.count))
                    }
                }
                .accessibilityLabel(Text("win_link_more"))
            case .phone:
                Button {
                    let chosen = link.missingOnPC.filter { phoneSelection.contains($0.id) }
                    link.upload(chosen)
                    phoneSelection.removeAll()
                } label: {
                    Text("echolink_send_selected \(phoneSelection.count)")
                }
                .disabled(phoneSelection.isEmpty || link.isTransferring)
            case .albums, .playlists:
                Button { Task { await link.refreshLibrary() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel(Text("win_link_refresh"))
            }
        }
    }
}

struct EchoLinkPCAlbum: Identifiable {
    let id: String
    let name: String
    let artist: String
    let songs: [EchoLinkPCSong]
}

/// One PC song: select it, or play, queue or download it.
struct EchoLinkPCSongRow: View {
    let song: EchoLinkPCSong
    let list: [EchoLinkPCSong]
    var selected = false
    var toggle: (() -> Void)?
    @State private var link = EchoLink.shared

    var body: some View {
        let onPhone = link.localSong(for: song) != nil
        Button {
            if onPhone || toggle == nil {
                link.play(onPC: list, startingAt: list.firstIndex(of: song) ?? 0)
            } else {
                toggle?()
            }
        } label: {
            HStack(spacing: 12) {
                EchoLinkArtwork(url: song.hasArtwork ? link.artworkURL(songID: song.id, revision: song.artwork) : nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: song.title).lineLimit(1)
                    Text(verbatim: [song.artist, song.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if onPhone {
                    Image(systemName: "iphone").foregroundStyle(.green)
                        .accessibilityLabel(Text("echolink_on_phone"))
                } else if toggle != nil {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading) {
            Button { link.play(onPC: list, startingAt: list.firstIndex(of: song) ?? 0) } label: {
                Label("win_link_play_on_pc", systemImage: "play.fill")
            }
            .tint(.accentColor)
            Button { link.playNext(onPC: [song]) } label: {
                Label("action_play_next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing) {
            if !onPhone && song.available {
                Button { link.download([song]) } label: { Label("win_link_download", systemImage: "arrow.down.circle") }
                    .tint(.green)
            }
        }
        .contextMenu {
            Button { link.play(onPC: list, startingAt: list.firstIndex(of: song) ?? 0) } label: {
                Label("win_link_play_on_pc", systemImage: "play.fill")
            }
            Button { link.playNext(onPC: [song]) } label: {
                Label("action_play_next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { link.addToQueue(onPC: [song]) } label: {
                Label("action_add_to_queue", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            if !onPhone && song.available {
                Divider()
                Button { link.download([song]) } label: { Label("win_link_download", systemImage: "arrow.down.circle") }
            }
        }
    }
}

/// What can be done with several PC songs at once.
struct EchoLinkPCSongsMenu: View {
    let songs: [EchoLinkPCSong]
    @State private var link = EchoLink.shared

    var body: some View {
        let missing = songs.filter { link.localSong(for: $0) == nil && $0.available }
        Button { link.play(onPC: songs, startingAt: 0) } label: { Label("win_link_play_on_pc", systemImage: "play.fill") }
        Button { link.play(onPC: songs.shuffled(), startingAt: 0) } label: { Label("echolink_shuffle_on_pc", systemImage: "shuffle") }
        Button { link.playNext(onPC: songs) } label: { Label("action_play_next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { link.addToQueue(onPC: songs) } label: { Label("action_add_to_queue", systemImage: "text.line.last.and.arrowtriangle.forward") }
        if !missing.isEmpty {
            Divider()
            Button { link.download(missing) } label: { Label("echolink_download_missing \(missing.count)", systemImage: "arrow.down.circle") }
        }
    }
}

struct EchoLinkPCPlaylistMenu: View {
    let playlist: EchoLinkPCPlaylist
    @State private var link = EchoLink.shared

    var body: some View {
        Button { link.playPlaylist(onPC: playlist) } label: { Label("win_link_play_on_pc", systemImage: "play.fill") }
        Button { link.playPlaylist(onPC: playlist, shuffle: true) } label: { Label("echolink_shuffle_on_pc", systemImage: "shuffle") }
        Divider()
        Button { Task { await link.receivePlaylist(playlist) } } label: { Label("echolink_get_on_phone", systemImage: "arrow.down.circle") }
            .disabled(link.isTransferring)
    }
}

/// An album or playlist on the PC.
struct EchoLinkPCSongsView: View {
    let title: String
    let subtitle: String?
    let songs: [EchoLinkPCSong]
    var playlist: EchoLinkPCPlaylist?
    @State private var link = EchoLink.shared

    var body: some View {
        let missing = songs.filter { link.localSong(for: $0) == nil && $0.available }
        List {
            Section {
                VStack(spacing: 14) {
                    EchoLinkArtwork(url: songs.first(where: \.hasArtwork).flatMap { link.artworkURL(songID: $0.id, revision: $0.artwork, large: true) }, size: 180, corner: 14)
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    VStack(spacing: 3) {
                        Text(verbatim: title).font(.title3.bold()).multilineTextAlignment(.center)
                        if let subtitle { Text(verbatim: subtitle).foregroundStyle(.secondary) }
                        Text(verbatim: String(format: String(localized: "win_link_count"), songs.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        Button {
                            if let playlist { link.playPlaylist(onPC: playlist) } else { link.play(onPC: songs, startingAt: 0) }
                        } label: {
                            Label("win_link_play_on_pc", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            if let playlist { link.playPlaylist(onPC: playlist, shuffle: true) } else { link.play(onPC: songs.shuffled(), startingAt: 0) }
                        } label: {
                            Label("shuffle_action", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    if let playlist {
                        Button { Task { await link.receivePlaylist(playlist) } } label: {
                            Label("echolink_get_on_phone", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(link.isTransferring)
                    } else if !missing.isEmpty {
                        Button { link.download(missing) } label: {
                            Label("echolink_download_missing \(missing.count)", systemImage: "arrow.down.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(link.isTransferring)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            if link.transfer != nil {
                Section { EchoLinkTransferCard() }
            }
            Section {
                ForEach(songs) { song in
                    EchoLinkPCSongRow(song: song, list: songs)
                }
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Send to <PC>" in a song's or playlist's options, once a PC is paired.
struct SendToPCButton: View {
    let songs: () -> [Song]
    var playlist: Playlist?
    @State private var link = EchoLink.shared

    var body: some View {
        if link.isPaired {
            Button {
                if let playlist {
                    Task { await link.sendPlaylist(playlist) }
                } else {
                    link.upload(songs().filter { $0.podcastEpisodeID == nil })
                }
            } label: {
                Label {
                    Text(verbatim: String(format: String(localized: "win_link_send_to_device"), link.pcName))
                } icon: {
                    Image(systemName: "desktopcomputer")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(link.isTransferring)
        }
    }
}
