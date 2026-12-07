import SwiftUI

/// Finds the album online, in the source Fetch searches in, to complete it.
struct AlbumCompletionView: View {
    let title: String
    let artist: String

    var body: some View {
        FetchCompletionView(target: .album(title: title, artist: artist))
    }
}
