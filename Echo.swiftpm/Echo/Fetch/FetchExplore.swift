import SwiftUI

// ============================================================
// MARK: - Explore (Mornye's home feed in Fetch)
// ============================================================
//
// What Mornye's home shows — the spotlight, quick picks, top albums and
// playlists, artists to discover — from the source Fetch searches in when
// it has a feed, else from the one Mornye uses. The last feed is kept on
// disk, so the page fills at once and refreshes behind it.

@MainActor
@Observable
final class FetchExploreStore {

    static let shared = FetchExploreStore()

    private(set) var feed: MornyeHomeFeed?
    private(set) var loading = false
    private(set) var error: String?

    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var loadedProvider: String?
    @ObservationIgnored private var started = false

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fetch-explore.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.cacheURL),
           let map = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            feed = MornyeHomeFeed(map)
            loadedProvider = map["requestedProvider"] as? String
        }
    }

    /// Loads the feed when it is missing, old, or for another source.
    func load(provider: String?, force: Bool = false) async {
        guard MornyePresenter.isIncluded, !loading else { return }
        let key = provider ?? ""
        let fresh = loadedAt.map { Date().timeIntervalSince($0) < 15 * 60 } ?? false
        if !force, fresh, loadedProvider == key, feed != nil { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await MornyeDownloader.shared.homeFeedMap(provider: provider)
            let loaded = MornyeHomeFeed(result)
            withAnimation(.snappy) {
                feed = loaded
                error = nil
            }
            loadedAt = Date()
            loadedProvider = key
            var stored = result
            stored["requestedProvider"] = key
            if JSONSerialization.isValidJSONObject(stored),
               let data = try? JSONSerialization.data(withJSONObject: stored) {
                try? data.write(to: Self.cacheURL, options: .atomic)
            }
        } catch {
            if feed == nil { self.error = error.localizedDescription }
        }
    }
}


/// The feed's sections, laid out as Mornye does.
struct FetchExploreFeed: View {
    /// The Mornye source Fetch searches in, whose feed is preferred.
    let provider: String?

    @State private var store = FetchExploreStore.shared

    var body: some View {
        Group {
            if let feed = store.feed, !feed.sections.isEmpty {
                VStack(alignment: .leading, spacing: 30) {
                    ForEach(feed.sections) { section in
                        switch section.layout {
                        case .featured:
                            FetchSpotlight(section: section)
                        case .quickPicks:
                            FetchQuickPicks(section: section)
                        case .shelf:
                            FetchExploreShelf(section: section)
                        }
                    }
                }
            } else if store.loading {
                FetchExploreSkeleton()
            }
        }
        .task(id: provider ?? "") { await store.load(provider: provider) }
    }
}

/// The greeting over the feed.
struct FetchGreeting: View {
    var source: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(Self.greetingKey))
                .font(.title.bold())
            if let source, !source.isEmpty {
                Text(String(format: EchoLocalization.string("fetch_explore_via"), source))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
    }

    static var greetingKey: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "fetch_greeting_morning"
        case 12..<17: "fetch_greeting_afternoon"
        case 17..<22: "fetch_greeting_evening"
        default: "fetch_greeting_night"
        }
    }
}


// MARK: - Spotlight

struct FetchSpotlight: View {
    let section: MornyeHomeFeed.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !section.title.isEmpty {
                FetchExploreTitle(section.title)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(section.items) { item in
                        FetchExploreLink(item: item) {
                            FetchSpotlightCard(item: item)
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in width - 40 }
                    }
                }
                .padding(.horizontal, 20)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

private struct FetchSpotlightCard: View {
    let item: MornyeItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.primary.opacity(0.06)
            AsyncImage(url: item.featuredCoverURL ?? item.coverURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 4) {
                if let heading = item.heading, !heading.isEmpty {
                    Text(heading.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Text(item.title)
                    .font(EchoDesign.sectionFont)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let line = item.detail ?? (item.artist.isEmpty ? nil : item.artist) {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2)
                }
            }
            .padding(18)
        }
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}


// MARK: - Quick picks

struct FetchQuickPicks: View {
    let section: MornyeHomeFeed.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FetchExploreTitle(section.title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(58), spacing: 8), count: max(1, min(4, section.items.count))),
                          spacing: 16) {
                    ForEach(section.items) { item in
                        FetchQuickPickRow(item: item)
                            .containerRelativeFrame(.horizontal) { width, _ in width - 56 }
                    }
                }
                .padding(.horizontal, 20)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

private struct FetchQuickPickRow: View {
    let item: MornyeItem

    var body: some View {
        HStack(spacing: 12) {
            FetchCoverView(url: item.coverURL, size: 54, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(item.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            FetchPreviewButton(key: "mornye|\(item.key)", title: item.title, artist: item.artist,
                               previewURL: item.previewURL, mornyeTrack: item.track, size: 30)
            MornyeDownloadButton(track: item)
        }
    }
}


// MARK: - Shelves

struct FetchExploreShelf: View {
    let section: MornyeHomeFeed.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FetchExploreTitle(section.title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(section.items) { item in
                        FetchExploreLink(item: item) {
                            FetchExploreCard(item: item)
                        }
                    }
                }
                .padding(.horizontal)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

private struct FetchExploreCard: View {
    let item: MornyeItem

    var body: some View {
        let round = item.kind == .artist
        VStack(alignment: round ? .center : .leading, spacing: 7) {
            ZStack(alignment: .bottomTrailing) {
                FetchCoverView(
                    url: item.coverURL,
                    symbol: round ? "music.mic" : item.kind == .track ? "music.note" : "square.stack.fill",
                    size: round ? 128 : 150,
                    cornerRadius: round ? 64 : 18
                )
                if item.kind == .track {
                    FetchPreviewButton(key: "mornye|\(item.key)", title: item.title, artist: item.artist,
                                       previewURL: item.previewURL, mornyeTrack: item.track, size: 34)
                        .background(.regularMaterial, in: Circle())
                        .padding(8)
                }
            }
            VStack(alignment: round ? .center : .leading, spacing: 1) {
                Text(item.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !round, !item.artist.isEmpty {
                    Text(item.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: 150, alignment: round ? .center : .leading)
        .contentShape(Rectangle())
    }
}


// MARK: - Shared

struct FetchExploreTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal)
    }
}

/// Opens an album, playlist or artist; a song asks to be downloaded.
struct FetchExploreLink<Label: View>: View {
    let item: MornyeItem
    @ViewBuilder let label: Label
    @Environment(\.mornyeAskDownload) private var ask

    var body: some View {
        if item.kind == .track {
            Button {
                guard MornyeFetchQueue.needsDownload(item) else { return }
                MornyeDownloadStart.start(.track(item), ask: ask)
            } label: { label }
            .buttonStyle(HomePressStyle())
        } else {
            NavigationLink { MornyeCollectionView(item: item) } label: { label }
                .buttonStyle(HomePressStyle())
        }
    }
}

private struct FetchExploreSkeleton: View {
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .frame(height: 230)
                .padding(.horizontal, 20)
            RoundedRectangle(cornerRadius: 5)
                .frame(width: 150, height: 18)
                .padding(.horizontal)
                .padding(.top, 10)
            HStack(spacing: 14) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .frame(width: 150, height: 150)
                }
            }
            .padding(.horizontal)
        }
        .foregroundStyle(Color.primary.opacity(pulse ? 0.09 : 0.05))
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }
}
