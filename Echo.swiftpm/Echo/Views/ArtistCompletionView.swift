import SwiftUI

/// Finds the artist online, in the source Fetch searches in, to download more of their songs.
struct ArtistCompletionView: View {
    let name: String

    var body: some View {
        FetchCompletionView(target: .artist(name: name))
    }
}
