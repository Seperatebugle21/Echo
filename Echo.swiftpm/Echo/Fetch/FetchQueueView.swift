import SwiftUI

struct FetchQueueView: View {

    @State private var manager =
        FetchManager.shared

    var body: some View {

        let layout = FetchQueueLayout(items: manager.items)

        List {

            Section {

                HStack(
                    alignment: .top,
                    spacing: 12
                ) {

                    Image(
                        systemName:
                            "arrow.down.app.fill"
                    )
                    .font(.title3)
                    .foregroundStyle(.blue)

                    VStack(
                        alignment: .leading,
                        spacing: 4
                    ) {

                        Text(
                            "fetchqueueview_keep_echo_open"
                        )
                        .font(
                            .subheadline
                                .weight(.semibold)
                        )

                        Text(
                            "fetchqueueview_keep_echo_open_description"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                // A List row would stay visible even when the label is empty.
                if !layout.pending.isEmpty {
                    FetchQueueSummary(items: manager.items)
                }
            }

            if layout.isEmpty {

                ContentUnavailableView(
                    "fetchqueueview_no_downloads",
                    systemImage:
                        "arrow.down.circle",
                    description:
                        Text(
                            "fetchqueueview_no_downloads_description"
                        )
                )

            } else {

                FetchQueueSections(layout: layout)
            }
        }
        .animation(.snappy(duration: 0.3), value: layout.signature)

        .echoBackground()

        .navigationTitle(
            "fetchqueueview_title"
        )

        .toolbar {

            if !manager.items.isEmpty {

                Menu {

                    if !layout.failed.isEmpty {
                        Button("fetchqueueview_retry_all", systemImage: "arrow.clockwise") {
                            manager.retry(layout.failed.flatMap(\.items))
                        }
                    }

                    Button("fetchqueueview_clear", systemImage: "checkmark.circle") {
                        withAnimation(.snappy) { manager.clearCompleted() }
                    }
                    .disabled(layout.failed.isEmpty && layout.completed.isEmpty)

                    if !layout.pending.isEmpty {
                        Button("fetchqueueview_cancel_remaining", systemImage: "xmark.circle", role: .destructive) {
                            withAnimation(.snappy) { manager.remove(layout.pending.flatMap(\.items)) }
                        }
                    }

                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .tint(.primary)
            }
        }
    }
}


// ============================================================
// MARK: - Sections
// ============================================================

/// Downloading now, failed and finished, each with its own rows.
struct FetchQueueSections: View {

    let layout: FetchQueueLayout

    var body: some View {

        if !layout.pending.isEmpty {
            Section {
                rows(layout.pending)
            } header: {
                header("fetchqueueview_section_downloading", count: layout.pending.reduce(0) { $0 + $1.items.count })
            }
        }

        if !layout.failed.isEmpty {
            Section {
                rows(layout.failed)
            } header: {
                HStack {
                    header("fetchqueueview_section_failed", count: layout.failed.reduce(0) { $0 + $1.items.count })
                    Spacer()
                    Button("fetchqueueview_retry_all") {
                        FetchManager.shared.retry(layout.failed.flatMap(\.items))
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(nil)
                    .buttonStyle(.borderless)
                }
            }
        }

        if !layout.completed.isEmpty {
            Section {
                rows(layout.completed)
            } header: {
                header("fetchqueueview_section_completed", count: layout.completed.reduce(0) { $0 + $1.items.count })
            }
        }
    }

    private func header(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text("\(count)")
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
    }

    private func rows(_ entries: [FetchQueueEntry]) -> some View {
        ForEach(entries) { entry in
            switch entry {
            case .song(let item):
                FetchItemRow(item: item)
                    .modifier(FetchDownloadedSongActions(item: item))
                    .swipeActions(edge: .trailing) {
                        Button("fetchqueueview_remove", systemImage: "trash", role: .destructive) {
                            withAnimation(.snappy) { FetchManager.shared.remove(item) }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if item.queueState == .failed {
                            Button("fetchqueueview_retry", systemImage: "arrow.clockwise") {
                                FetchManager.shared.retry(item)
                            }
                            .tint(.blue)
                        }
                    }

            case .group(let group, let items):
                NavigationLink {
                    FetchGroupView(group: group)
                } label: {
                    FetchGroupRow(group: group, items: items)
                }
                .swipeActions(edge: .trailing) {
                    Button("fetchqueueview_remove", systemImage: "trash", role: .destructive) {
                        withAnimation(.snappy) { FetchManager.shared.remove(items) }
                    }
                }
                .swipeActions(edge: .leading) {
                    if items.contains(where: { $0.queueState == .failed }) {
                        Button("fetchqueueview_retry", systemImage: "arrow.clockwise") {
                            FetchManager.shared.retry(items.filter { $0.queueState == .failed })
                        }
                        .tint(.blue)
                    }
                }
            }
        }
    }
}


// ============================================================
// MARK: - Summary
// ============================================================

/// "2 downloading · 14 waiting" with the time left for all of them.
struct FetchQueueSummary: View {

    let items: [FetchItem]
    var only: Set<UUID>? = nil

    var body: some View {

        let songs = only.map { ids in items.filter { ids.contains($0.id) } } ?? items
        let active = songs.filter { $0.activity == .active }.count
        let queued = songs.filter { $0.activity == .queued }.count

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if active > 0 {
                    Label(String(format: EchoLocalization.string("fetchqueueview_summary_active"), active),
                          systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                }
                if active > 0 && queued > 0 {
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                }
                if queued > 0 {
                    Text(String(format: EchoLocalization.string("fetchqueueview_summary_queued"), queued))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()

            FetchTimeRemainingLabel(items: items, only: only, font: .subheadline)
        }
        .padding(.vertical, 2)
    }
}


// ============================================================
// MARK: - Album or Playlist
// ============================================================

/// The songs of one album or playlist download.
struct FetchGroupView: View {

    let group: FetchGroup

    @State private var manager = FetchManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {

        let songs = manager.items(in: group)
        let layout = FetchQueueLayout(items: songs, grouped: false)

        List {

            Section {
                FetchGroupHeader(group: group, items: songs)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))

                if !layout.pending.isEmpty {
                    FetchQueueSummary(items: manager.items, only: Set(songs.map(\.id)))
                }
            }

            FetchQueueSections(layout: layout)
        }
        .animation(.snappy(duration: 0.3), value: layout.signature)
        .echoBackground()
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                if !layout.failed.isEmpty {
                    Button("fetchqueueview_retry_all", systemImage: "arrow.clockwise") {
                        manager.retry(layout.failed.flatMap(\.items))
                    }
                }
                if !layout.pending.isEmpty {
                    Button("fetchqueueview_cancel_remaining", systemImage: "xmark.circle", role: .destructive) {
                        withAnimation(.snappy) { manager.remove(layout.pending.flatMap(\.items)) }
                    }
                }
                Button("fetchqueueview_remove_group", systemImage: "trash", role: .destructive) {
                    manager.remove(songs)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .tint(.primary)
        }
        .onChange(of: songs.isEmpty) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }
}

private struct FetchGroupHeader: View {

    let group: FetchGroup
    let items: [FetchItem]

    var body: some View {
        HStack(spacing: 16) {
            FetchCoverView(
                url: group.artworkURL ?? items.first?.artworkURL,
                symbol: group.kind == .album ? "square.stack.fill" : "music.note.list",
                size: 92,
                cornerRadius: 16
            )
            .shadow(color: .black.opacity(0.18), radius: 10, y: 5)

            VStack(alignment: .leading, spacing: 6) {
                Text(group.title)
                    .font(.title3.bold())
                    .lineLimit(2)
                Text(group.caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                FetchGroupStatus(items: items)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}

struct FetchGroupRow: View {

    let group: FetchGroup
    let items: [FetchItem]

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                // A stack of covers: this row holds several songs.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(0.18))
                    .frame(width: 44, height: 44)
                    .offset(y: -6)
                FetchCoverView(
                    url: group.artworkURL ?? items.first?.artworkURL,
                    symbol: group.kind == .album ? "square.stack.fill" : "music.note.list",
                    size: 52
                )
                .offset(y: 2)
            }
            .frame(width: 52, height: 58)

            VStack(alignment: .leading, spacing: 4) {
                Text(group.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(group.caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                FetchGroupStatus(items: items)
            }
        }
        .padding(.vertical, 2)
    }
}

/// "Downloading 3 of 12" with a bar, or how the album ended.
private struct FetchGroupStatus: View {

    let items: [FetchItem]

    var body: some View {

        let total = items.count
        let completed = items.filter { $0.queueState == .completed }.count
        let failed = items.filter { $0.queueState == .failed }.count
        let pending = total - completed - failed

        if pending > 0 {
            let progress = items.reduce(0.0) { sum, item in
                switch item.queueState {
                case .completed, .failed: return sum + 1
                case .pending: return sum + (item.status.progress ?? 0)
                }
            } / Double(max(total, 1))

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(String(format: EchoLocalization.string("fetchqueueview_group_progress"), completed + failed, total))
                    Spacer()
                    Text("\(Int(progress * 100))%")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                ProgressView(value: progress)
                    .animation(.linear(duration: 0.25), value: progress)
            }
        } else if failed > 0 {
            HStack(spacing: 8) {
                Label(String(format: EchoLocalization.string("fetchqueueview_group_failed"), failed),
                      systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                if completed > 0 {
                    Label(String(format: EchoLocalization.string("fetchqueueview_group_completed"), completed),
                          systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            .font(.caption)
            .monospacedDigit()
        } else {
            Label(String(format: EchoLocalization.string("fetchqueueview_group_completed"), completed),
                  systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
                .monospacedDigit()
        }
    }
}


// ============================================================
// MARK: - Song
// ============================================================

struct FetchItemRow: View {

    let item: FetchItem

    var body: some View {

        HStack(spacing: 12) {

            FetchCoverView(url: item.artworkURL)

            VStack(
                alignment: .leading,
                spacing: 4
            ) {

                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)

                Text(item.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                statusView
            }

            Spacer(minLength: 0)

            if item.queueState == .failed {
                Button {
                    FetchManager.shared.retry(item)
                } label: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("fetchqueueview_retry"))
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var statusView:
        some View {

        switch item.status {

        case .queued:

            Text(
                "fetchqueueview_queued"
            )
            .font(.caption)
            .foregroundStyle(.secondary)

        case .preparing(
            let progress
        ):

            activeProgress(
                title:
                    item.waitsForVerification
                    ? String(localized: "fetch_status_verifying")
                    : String(
                        localized:
                            "fetchqueueview_preparing"
                    ),
                progress:
                    progress
            )

        case .downloading(
            let progress
        ):

            activeProgress(
                title:
                    String(
                        localized:
                            "fetchqueueview_downloading"
                    ),
                progress:
                    progress
            )

        case .processing(
            let progress
        ):

            activeProgress(
                title:
                    String(
                        localized:
                            "fetchqueueview_encoding_mp3"
                    ),
                progress:
                    progress
            )

        case .completed:

            Label(
                "fetchqueueview_completed",
                systemImage:
                    "checkmark.circle.fill"
            )
            .font(.caption)
            .foregroundStyle(.green)

        case .failed(
            let message
        ):

            VStack(
                alignment: .leading,
                spacing: 2
            ) {

                Label(
                    "fetchqueueview_download_failed",
                    systemImage:
                        "exclamationmark.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.red)

                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private func activeProgress(
        title: String,
        progress: Double
    ) -> some View {

        let safeProgress =
            min(
                max(
                    progress,
                    0
                ),
                1
            )

        return VStack(
            alignment: .leading,
            spacing: 3
        ) {

            HStack {

                Text(title)

                Spacer()

                Text(
                    "\(Int(safeProgress * 100))%"
                )
                .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ProgressView(
                value: safeProgress
            )
            .animation(.linear(duration: 0.25), value: safeProgress)
        }
    }
}


// ============================================================
// MARK: - Artwork
// ============================================================

/// A cover, or a symbol on a soft tile while there is none.
struct FetchCoverView: View {

    let url: URL?
    var symbol = "music.note"
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 8

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let url {
                AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}


/// A finished download plays on tap and opens the song menu when held,
/// once the song is in the library.
struct FetchDownloadedSongActions: ViewModifier {
    let item: FetchItem
    @State private var library = MusicLibraryManager.shared

    private var song: Song? {
        guard item.queueState == .completed else { return nil }
        _ = library.songRevision
        return library.songMatching(title: item.title, artist: item.artist)
    }

    func body(content: Content) -> some View {
        if let song {
            content
                .contentShape(Rectangle())
                .onTapGesture { play(song) }
                .songLongPressOptions(song)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("fetch_downloaded_play_hint"))
        } else {
            content
        }
    }

    private func play(_ song: Song) {
        let player = AudioPlayerManager.shared
        guard let url = library.getURL(for: song), FileManager.default.fileExists(atPath: url.path) else { return }
        player.lastPlaybackDirection = .fade
        player.play(song: song, url: url, queue: [song])
        player.allSongs = library.songs
        player.fillAutoNext(from: library.songs)
    }
}
