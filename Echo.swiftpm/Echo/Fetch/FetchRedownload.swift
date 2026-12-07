import SwiftUI

// ============================================================
// MARK: - Downloading a song again
// ============================================================
//
// A song Echo already has keeps its check in Fetch's results. Tapping the
// check offers to download it again: after a warning, the new download
// replaces the old file, cover, title, artist and album, while the song
// keeps its plays, favorites and playlists (it keeps its id).

enum FetchReplacement {
    /// The library song that downloads queued in this task replace.
    @TaskLocal static var songID: UUID?
}

/// The check of a song in the library, with "Download Again" behind it.
struct FetchInLibraryCheck: View {
    let song: Song
    var size: CGFloat = 30
    let redownload: () -> Void

    @State private var confirming = false

    var body: some View {
        Menu {
            Section {
                Button {
                    confirming = true
                } label: {
                    Label("fetch_redownload", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("fetch_in_library")
            }
        } label: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: size * 0.8))
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .alert(Text("fetch_redownload_title"), isPresented: $confirming) {
            Button("fetch_redownload_confirm", role: .destructive) { redownload() }
            Button("action_cancel", role: .cancel) {}
        } message: {
            Text(String(format: EchoLocalization.string("fetch_redownload_message"), song.title))
        }
        .accessibilityLabel(Text("catalog_downloaded"))
        .accessibilityHint(Text("fetch_redownload"))
    }
}
