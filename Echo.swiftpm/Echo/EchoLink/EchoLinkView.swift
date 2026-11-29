import SwiftUI

/// Settings → Connect to PC.
struct EchoLinkView: View {
    @State private var link = EchoLink.shared
    @State private var hostInput = ""
    @State private var codeInput = ""
    @State private var pairing = false
    @State private var busy = false
    @State private var volume: Double = 1
    @State private var editingVolume = false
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
        .onChange(of: link.isPaired) { if link.isPaired { link.startPolling() } }
        .onChange(of: link.player?.volume) { if !editingVolume, let value = link.player?.volume { volume = value } }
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

        if let transfer = link.transfer {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(LocalizedStringKey(transfer.titleKey)).font(.headline)
                    ProgressView(value: Double(transfer.done), total: Double(max(1, transfer.total)))
                    Text(verbatim: "\(transfer.done) / \(transfer.total) · \(transfer.current)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Button("echolink_cancel_transfer", role: .destructive) { link.cancelTransfer() }
            }
        }

        if let message = link.message {
            Section {
                Text(verbatim: message).font(.subheadline)
                    .onTapGesture { link.message = nil }
            }
        }

        remoteSection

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
            NavigationLink {
                EchoLinkPCLibraryView()
            } label: {
                Label("echolink_choose_songs", systemImage: "music.note.list")
            }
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

    // MARK: - Remote control

    @ViewBuilder private var remoteSection: some View {
        Section {
            if let player = link.player, player.hasSong {
                HStack(spacing: 12) {
                    AsyncImage(url: player.songId.flatMap { player.artwork != nil ? link.artworkURL(songID: $0) : nil }) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "music.note").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.quaternary)
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(.rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: player.title ?? "").font(.headline).lineLimit(1)
                        Text(verbatim: player.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if let duration = player.duration, duration > 0 {
                    ProgressView(value: min(player.position ?? 0, duration), total: duration)
                        .tint(.primary)
                }
                HStack {
                    controlButton(player.shuffle == true ? "shuffle.circle.fill" : "shuffle", label: "shuffle_action") { link.command("shuffle") }
                    Spacer()
                    controlButton("backward.fill", label: "previous_track_action") { link.command("previous") }
                    Spacer()
                    controlButton(player.playing ? "pause.circle.fill" : "play.circle.fill", label: player.playing ? LocalizedStringKey("pause_action") : LocalizedStringKey("play_action"), size: 40) { link.command("toggle") }
                    Spacer()
                    controlButton("forward.fill", label: "next_track_action") { link.command("next") }
                    Spacer()
                    controlButton(player.`repeat` == "one" ? "repeat.1" : "repeat", label: "repeat_action", active: player.`repeat` != nil && player.`repeat` != "off") { link.command("repeat") }
                }
                .buttonStyle(.plain)
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $volume, in: 0...1) { editing in
                        editingVolume = editing
                        if !editing { link.command("volume", value: volume) }
                    }
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
            } else {
                Text("echolink_nothing_playing").foregroundStyle(.secondary)
            }
        } header: {
            Text("echolink_remote_header")
        }
    }

    private func controlButton(_ symbol: String, label: LocalizedStringKey, size: CGFloat = 22, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

/// The PC's songs: download some to this iPhone or play them on the PC.
struct EchoLinkPCLibraryView: View {
    @State private var link = EchoLink.shared
    @State private var query = ""
    @State private var selection: Set<String> = []

    private var songs: [EchoLinkPCSong] {
        let all = link.library?.songs ?? []
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { "\($0.title) \($0.artist) \($0.album ?? "")".localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        List(songs) { song in
            let onPhone = link.localSong(for: song) != nil
            HStack(spacing: 12) {
                AsyncImage(url: song.hasArtwork ? link.artworkURL(songID: song.id) : nil) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary)
                }
                .frame(width: 44, height: 44)
                .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: song.title).lineLimit(1)
                    Text(verbatim: song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if onPhone {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel(Text("echolink_on_phone"))
                } else {
                    Image(systemName: selection.contains(song.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selection.contains(song.id) ? Color.accentColor : Color.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !onPhone else { return }
                if selection.contains(song.id) { selection.remove(song.id) } else { selection.insert(song.id) }
            }
            .swipeActions(edge: .leading) {
                Button {
                    let list = songs
                    link.play(onPC: list, startingAt: list.firstIndex(of: song) ?? 0)
                } label: { Label("echolink_play_on_pc", systemImage: "desktopcomputer") }
                .tint(.accentColor)
            }
        }
        .searchable(text: $query)
        .navigationTitle("echolink_pc_library")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let chosen = (link.library?.songs ?? []).filter { selection.contains($0.id) }
                    link.download(chosen)
                    selection.removeAll()
                } label: {
                    Label("echolink_download_selected", systemImage: "arrow.down.circle")
                }
                .disabled(selection.isEmpty || link.isTransferring)
            }
        }
        .overlay {
            if link.library == nil { ProgressView() }
        }
        .task { if link.library == nil { await link.refreshLibrary() } }
    }
}
