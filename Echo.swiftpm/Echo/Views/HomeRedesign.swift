import SwiftUI

// The calmer Home: a greeting, chips to narrow Home down, a grid of shortcuts,
// numbered lists and plain rows next to the cover rails.

// MARK: - Greeting

enum HomeGreeting {
    /// "Good morning" until noon, "Good afternoon" until six, then "Good evening".
    static func key(for date: Date = Date()) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "fetch_greeting_morning"
        case 12..<18: "fetch_greeting_afternoon"
        default: "fetch_greeting_evening"
        }
    }

    static func dateLine(for date: Date = Date()) -> String {
        date.formatted(Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(EchoLanguage.current.locale))
            .uppercased(with: EchoLanguage.current.locale)
    }
}

// MARK: - Filter chips

struct HomeFilterBar: View {
    @Binding var selection: HomeFilter
    private var chipShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: EchoTheme.shared.style == .standard ? 18 : EchoDesign.cornerRadius(18), style: .continuous)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var chip

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(HomeFilter.allCases) { filter in
                    let selected = filter == selection
                    Button {
                        guard !selected else { return }
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { selection = filter }
                    } label: {
                        Text(LocalizedStringKey(filter.titleKey))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? EchoDesign.onSignal : Color.primary)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background {
                                if selected {
                                    chipShape.fill(EchoDesign.signal())
                                        .matchedGeometryEffect(id: "chip", in: chip)
                                } else {
                                    chipShape.fill(EchoDesign.surface)
                                }
                            }
                            .contentShape(chipShape)
                    }
                    .buttonStyle(HomePressStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Shortcut grid

/// One shortcut: a cover on the left, the name next to it.
struct HomeShortcutTile: View {
    let title: Text
    let symbol: String
    let song: Song?
    var accent = false
    private let theme = EchoTheme.shared

    var body: some View {
        let radius = EchoDesign.cornerRadius(10)
        HStack(spacing: 12) {
            ZStack {
                Rectangle().fill(accent ? EchoDesign.signal() : EchoDesign.surfaceSunken)
                if let song, !accent {
                    SongArtworkView(song: song, cornerRadius: 0)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(accent ? EchoDesign.onSignal : Color.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .clipped()
            .accessibilityHidden(true)
            title
                .font(theme.style == .crate ? Font.subheadline.weight(.heavy).width(.condensed) : .subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .frame(height: 56)
        .frame(maxWidth: .infinity, alignment: .leading)
        .echoSurface(10)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .contentShape(.rect(cornerRadius: radius))
    }
}

// MARK: - Lists

/// A song as a row: cover, title and artist, and something on the right.
struct HomeSongRow: View {
    let song: Song
    var rank: Int?
    var detail: String?
    let play: () -> Void
    let options: () -> Void
    @Environment(AudioPlayerManager.self) private var player

    var body: some View {
        let current = player.currentSong?.id == song.id
        Button(action: play) {
            HStack(spacing: 14) {
                if let rank {
                    Text(verbatim: "\(rank)")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(rank <= 3 ? Color.accentColor : Color.secondary)
                        .frame(width: 22)
                }
                SongArtworkView(song: song, cornerRadius: 9)
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).font(.body.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(current ? Color.accentColor : Color.primary)
                    Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if current && player.isPlaying {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, options: .repeating)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                } else if let detail {
                    Text(verbatim: detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 7)
            .contentShape(.rect)
        }
        .buttonStyle(HomePressStyle())
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in options() })
        .accessibilityLabel(Text("\(song.title), \(song.artist)"))
        .accessibilityHint("home_song_options_hint")
        .accessibilityAction(named: Text("home_song_options")) { options() }
    }
}

/// Rows with thin lines between them, inset like the rest of Home.
struct HomeSongList: View {
    let songs: [Song]
    var ranked = false
    var detail: (Song) -> String? = { _ in nil }
    let play: (Song) -> Void
    let options: (Song) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                HomeSongRow(song: song, rank: ranked ? index + 1 : nil, detail: detail(song),
                            play: { play(song) }, options: { options(song) })
                if index < songs.count - 1 {
                    Divider().padding(.leading, ranked ? 98 : 62)
                }
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Top of the week

/// The songs played longest this week, numbered.
struct HomeTopWeekSection: View {
    let play: (Song, [Song]) -> Void
    let options: (Song) -> Void
    @Environment(MusicLibraryManager.self) private var library
    @State private var model = HomeSmartSectionsModel.shared

    var body: some View {
        let ranked = model.week.topSongs.isEmpty ? model.previousWeek.topSongs : model.week.topSongs
        let minutes = Dictionary(ranked.map { ($0.id, $0.seconds) }, uniquingKeysWith: { first, _ in first })
        let songs = ranked.compactMap { library.song(withID: $0.id) }.filter { $0.podcastEpisodeID == nil }
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HomeSectionLink(title: "home_top_week") { ListeningStatisticsView() }
                HomeSongList(songs: songs, ranked: true, detail: { song in
                    minutes[song.id].map { String(format: EchoLocalization.string("home_top_week_minutes"), max(1, Int(($0 / 60).rounded()))) }
                }, play: { play($0, songs) }, options: options)
            }
        }
    }
}
