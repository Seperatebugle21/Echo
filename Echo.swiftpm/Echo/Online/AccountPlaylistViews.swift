import SwiftUI

// ============================================================
// MARK: - Playlists on all devices: screens
// ============================================================

/// The switch in Echo Online, with the state of the sync and the playlists that are not online.
struct OnlineAccountPlaylistsCard: View {
    @State private var sync = AccountPlaylistSync.shared
    private var library: MusicLibraryManager { MusicLibraryManager.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { sync.isEnabled }, set: { sync.setEnabled($0) })) {
                HStack(spacing: 12) {
                    Image(systemName: "icloud.and.arrow.up").font(.title3).foregroundStyle(.tint).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: OL("online_account_playlists")).font(.headline)
                        Text(verbatim: OL("online_account_playlists_detail")).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if sync.isEnabled {
                HStack(spacing: 6) {
                    if sync.isSyncing {
                        ProgressView().controlSize(.mini)
                        Text(verbatim: OL("online_account_playlists_syncing"))
                    } else if let error = sync.lastError {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(verbatim: OL("online_account_playlists_error") + " " + error).lineLimit(2)
                    } else if let date = sync.lastSync {
                        Image(systemName: "checkmark.icloud").foregroundStyle(.secondary)
                        Text(verbatim: OL("online_account_playlists_synced", relative(date)))
                    }
                    Spacer(minLength: 0)
                    Button(OL("online_account_sync_now")) { Task { await sync.sync() } }
                        .font(.caption.weight(.semibold))
                        .disabled(sync.isSyncing)
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                let problems = sync.issues.keys.compactMap { id in library.playlists.first { $0.id == id } }
                    .sorted { $0.displayName().localizedCaseInsensitiveCompare($1.displayName()) == .orderedAscending }
                if !problems.isEmpty {
                    Divider()
                    Text(verbatim: OL("online_account_playlists_issues", problems.count))
                        .font(.subheadline.weight(.semibold))
                    ForEach(problems) { playlist in
                        AccountPlaylistIssueBanner(playlist: playlist, compact: true)
                    }
                }
            }
        }
        .padding(16)
        .background(.thinMaterial, in: .rect(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 20)
        .animation(.snappy, value: sync.isEnabled)
    }
}

/// "Not online", the reason, and "Try again" (which brings the choices back).
struct AccountPlaylistIssueBanner: View {
    let playlist: Playlist
    var compact = false
    @State private var sync = AccountPlaylistSync.shared

    var body: some View {
        if let issue = sync.issues[playlist.id] {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "icloud.slash").foregroundStyle(.orange).font(.body.weight(.semibold))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: compact ? playlist.displayName() : OL("online_account_not_online"))
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: reason(issue)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(OL("online_account_try_again")) { sync.retry(playlist.id) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(compact ? 0 : 14)
            .background {
                if !compact { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.orange.opacity(0.12)) }
            }
        }
    }

    private func reason(_ issue: AccountPlaylistSync.Issue) -> String {
        switch issue {
        case .conflict: OL("online_account_reason_conflict", playlist.displayName())
        case .excluded: OL("online_account_reason_excluded")
        case .failed(let message): OL("online_account_reason_failed", message)
        }
    }
}

/// The choice when the account has a playlist with the same name and other songs.
struct AccountPlaylistConflictSheet: View {
    let conflict: AccountPlaylistSync.Conflict
    @State private var sync = AccountPlaylistSync.shared
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.icloud.fill").font(.largeTitle).foregroundStyle(.orange)
                Text(verbatim: OL("online_account_conflict_title")).font(.title2.weight(.bold))
            }
            Text(verbatim: OL("online_account_conflict_message", conflict.name, conflict.onlyHere, conflict.onlyOnline))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            if !conflict.remoteDevice.isEmpty {
                Text(verbatim: OL("online_account_conflict_device", conflict.remoteDevice, conflict.remoteCount, conflict.localCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            VStack(spacing: 10) {
                choice("arrow.triangle.merge", "online_account_merge", "online_account_merge_detail", prominent: true) {
                    working = true
                    await sync.merge(conflict)
                }
                choice("square.on.square", "online_account_keep_both", "online_account_keep_both_detail") {
                    working = true
                    await sync.keepBoth(conflict)
                }
                choice("iphone", "online_account_keep_here", "online_account_keep_here_detail") {
                    sync.keepHere(conflict)
                }
            }
            .disabled(working)
            Button(OL("online_account_later")) { sync.decideLater() }
                .frame(maxWidth: .infinity)
                .disabled(working)
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(working)
        .overlay { if working { ProgressView() } }
    }

    private func choice(_ symbol: String, _ title: String, _ detail: String, prominent: Bool = false,
                        action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: OL(title)).font(.headline)
                    Text(verbatim: OL(detail)).font(.caption).opacity(0.8).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.thinMaterial),
                        in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(HomePressStyle())
    }
}

/// In a synced playlist: the songs this device has not downloaded, each with a download
/// button, and one button for all of them.
struct AccountMissingTracksSection: View {
    let playlist: Playlist
    let tint: Color
    @State private var sync = AccountPlaylistSync.shared
    @State private var choices: MornyeDownloadRequest?

    var body: some View {
        let missing = sync.missingTracks(in: playlist)
        if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: OL("online_account_missing")).font(.title3.weight(.bold)).foregroundStyle(tint)
                        Text(verbatim: OL("online_account_missing_count", missing.count)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    let pending = missing.filter { !sync.isRequested($0) }
                    Button {
                        sync.download(pending, into: playlist) { choices = $0 }
                    } label: {
                        Label(OL("online_account_download_all"), systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(tint)
                    .disabled(pending.isEmpty)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 6)

                ForEach(missing, id: \.key) { track in
                    row(track)
                }
            }
            .sheet(item: $choices) { MornyeDownloadSheet(request: $0) }
        }
    }

    private func row(_ track: OnlineTrack) -> some View {
        let requested = sync.isRequested(track)
        return HStack(spacing: 14) {
            OnlineTrackCover(track: track, cornerRadius: 10, tint: tint)
                .frame(width: 48, height: 48)
                .opacity(0.55)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.body.weight(.semibold)).foregroundStyle(tint.opacity(0.7)).lineLimit(1)
                Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if requested {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(Text(verbatim: OL("online_account_requested")))
            } else {
                Button {
                    sync.download([track], into: playlist) { choices = $0 }
                } label: {
                    Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(tint)
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: OL("online_account_download")))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
        .contextMenu {
            Button(OL("online_account_download"), systemImage: "arrow.down.circle") {
                sync.download([track], into: playlist) { choices = $0 }
            }
            .disabled(requested)
            Button(OL("online_account_remove"), systemImage: "minus.circle", role: .destructive) {
                sync.remove(track, from: playlist)
            }
        }
    }
}
