import SwiftUI
import Charts

/// Listening overview: this week, month or year, any earlier one, and how it compares.
struct ListeningStatisticsView: View {
    @State private var kind: ListeningPeriodKind = .week
    /// 0 is the current period, 1 the one before, and so on.
    @State private var offset = 0
    @State private var report: Report?
    private let engine = RecommendationManager.shared
    private var library: MusicLibraryManager { MusicLibraryManager.shared }

    struct Report: Sendable {
        var current: ListeningWeek
        var previous: ListeningWeek
        /// Recent periods, newest first, for the history list.
        var history: [(offset: Int, summary: ListeningWeek)]
    }

    private struct Key: Equatable { let kind: ListeningPeriodKind; let offset: Int; let revision: Int }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("", selection: $kind) {
                    ForEach(ListeningPeriodKind.allCases) { Text(LocalizedStringKey("stats_period_\($0.rawValue)")).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: kind) { offset = 0 }

                periodHeader
                if let report {
                    hero(report)
                    metrics(report.current)
                    if report.current.seconds > 0 {
                        chart(report.current)
                        topArtistSpotlight(report.current)
                        topSongs(report.current)
                        topArtists(report.current)
                    }
                    history(report)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
                Text("smart_tracking_since \(engine.trackingStartedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.bottom, 110)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .animation(.smooth(duration: 0.3), value: offset)
            .animation(.smooth(duration: 0.3), value: kind)
        }
        .echoBackground()
        .navigationTitle("stats_title")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Key(kind: kind, offset: offset, revision: Int(truncatingIfNeeded: engine.revision))) { await load() }
    }

    // MARK: - Data

    private func load() async {
        let events = engine.listeningEvents, kind = kind, offset = offset
        let started = engine.trackingStartedAt, now = Date()
        let count = kind == .year ? 5 : 12
        let result = await Task.detached(priority: .userInitiated) { () -> Report in
            let calendar = Calendar.current
            func summary(_ offset: Int, top: Int) -> ListeningWeek {
                ListeningWeek.calculate(events: events, interval: kind.interval(offset: offset, from: now, calendar: calendar),
                                        bucket: kind.bucket, topLimit: top, calendar: calendar)
            }
            var history: [(Int, ListeningWeek)] = []
            for index in 0..<count {
                let interval = kind.interval(offset: index, from: now, calendar: calendar)
                guard interval.end > started else { break }
                history.append((index, summary(index, top: 0)))
            }
            return Report(current: summary(offset, top: 10), previous: summary(offset + 1, top: 0), history: history)
        }.value
        guard !Task.isCancelled else { return }
        report = result
    }

    private var canGoBack: Bool { kind.interval(offset: offset + 1).end > engine.trackingStartedAt }

    // MARK: - Labels

    private var locale: Locale { EchoLanguage.current.locale }

    private func title(for offset: Int) -> String {
        if offset <= 1 { return EchoLocalization.string("stats_\(offset == 0 ? "this" : "last")_\(kind.rawValue)") }
        return range(for: kind.interval(offset: offset))
    }

    private func range(for interval: DateInterval) -> String {
        let last = interval.end.addingTimeInterval(-1)
        switch kind {
        case .week:
            let style = Date.FormatStyle(locale: locale).day().month(.abbreviated)
            return interval.start.formatted(style) + " – " + last.formatted(style.year())
        case .month:
            return interval.start.formatted(Date.FormatStyle(locale: locale).month(.wide).year())
        case .year:
            return interval.start.formatted(Date.FormatStyle(locale: locale).year())
        }
    }

    private func bucketLabel(_ date: Date) -> String {
        kind == .year ? date.formatted(Date.FormatStyle(locale: locale).month(.wide))
            : date.formatted(Date.FormatStyle(locale: locale).weekday(.wide).day().month(.abbreviated))
    }

    // MARK: - Sections

    private var periodHeader: some View {
        HStack {
            Button { offset += 1 } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }
                .disabled(!canGoBack)
                .accessibilityLabel(Text("stats_previous_period"))
            Spacer()
            VStack(spacing: 2) {
                Text(title(for: offset)).font(.headline)
                if offset <= 1 {
                    Text(range(for: kind.interval(offset: offset))).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentTransition(.numericText())
            Spacer()
            Button { offset -= 1 } label: { Image(systemName: "chevron.right").frame(width: 40, height: 40) }
                .disabled(offset == 0)
                .accessibilityLabel(Text("stats_next_period"))
        }
        .font(.body.weight(.semibold))
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private func hero(_ report: Report) -> some View {
        let current = report.current, previous = report.previous
        return VStack(alignment: .leading, spacing: 10) {
            Label("smart_listening_time", systemImage: "headphones")
                .font(.subheadline.weight(.semibold)).opacity(0.9)
            Text(SmartMusicFormatting.duration(current.seconds))
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5).lineLimit(1)
                .contentTransition(.numericText())
            if current.seconds > 0 {
                HStack(spacing: 8) {
                    changeBadge(current: current.seconds, previous: previous.seconds)
                    Spacer(minLength: 0)
                    if kind != .year {
                        Text(String(format: EchoLocalization.string("stats_average_day"),
                                    SmartMusicFormatting.duration(current.seconds / Double(max(1, current.activeDays)))))
                            .font(.caption).opacity(0.9)
                    }
                }
            } else {
                Text("stats_empty").font(.callout).opacity(0.9)
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "waveform")
                        .font(.system(size: 110, weight: .bold))
                        .foregroundStyle(.white.opacity(0.12))
                        .offset(x: 18, y: -10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .shadow(color: Color.accentColor.opacity(0.3), radius: 16, y: 8)
    }

    private func changeBadge(current: Double, previous: Double) -> some View {
        let text: String, symbol: String
        if previous <= 0 {
            text = EchoLocalization.string("stats_new"); symbol = "sparkles"
        } else {
            let change = (current / previous - 1) * 100
            text = change.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always())) + "% "
                + EchoLocalization.string("stats_vs_previous_\(kind.rawValue)")
            symbol = change >= 0 ? "arrow.up.right" : "arrow.down.right"
        }
        return Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.2), in: Capsule())
    }

    private func metrics(_ summary: ListeningWeek) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            metric("play.circle.fill", summary.plays.formatted(), "smart_songs")
            metric("music.note.list", summary.songs.formatted(), "stats_different_songs")
            metric("person.2.fill", summary.artists.formatted(), "smart_artists")
            metric("calendar", summary.activeDays.formatted(), "stats_active_days")
        }
    }

    private func metric(_ symbol: String, _ value: String, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.title3.bold()).monospacedDigit().contentTransition(.numericText())
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .smartCard()
    }

    private func chart(_ summary: ListeningWeek) -> some View {
        let peak = summary.days.max { $0.seconds < $1.seconds }
        let used = summary.days.filter { $0.seconds > 0 }
        let average = used.isEmpty ? 0 : used.reduce(0) { $0 + $1.seconds } / Double(used.count) / 60
        let unit: Calendar.Component = kind == .year ? .month : .day
        return VStack(alignment: .leading, spacing: 12) {
            Text(kind == .year ? "stats_time_per_month" : "stats_time_per_day").font(.headline)
            Chart {
                ForEach(summary.days) { day in
                    BarMark(x: .value(EchoLocalization.string("smart_day"), day.id, unit: unit),
                            y: .value(EchoLocalization.string("smart_minutes"), day.seconds / 60))
                        .foregroundStyle(day.id == peak?.id
                                         ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                                         : AnyShapeStyle(Color.accentColor.opacity(0.35)))
                        .cornerRadius(kind == .month ? 3 : 6)
                        .accessibilityLabel(bucketLabel(day.id))
                        .accessibilityValue(SmartMusicFormatting.duration(day.seconds))
                }
                if average > 0 {
                    RuleMark(y: .value("avg", average))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                }
            }
            .chartXAxis {
                if kind == .week {
                    AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) }
                } else if kind == .month {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.day()) }
                } else {
                    AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.narrow), centered: true) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .environment(\.locale, locale)
            .frame(height: 170)
            if let peak, peak.seconds > 0 {
                Label(String(format: EchoLocalization.string(kind == .year ? "stats_busiest_month" : "stats_busiest_day"),
                             bucketLabel(peak.id) + " · " + SmartMusicFormatting.duration(peak.seconds)),
                      systemImage: "flame.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .smartCard()
    }

    @ViewBuilder
    private func topArtistSpotlight(_ summary: ListeningWeek) -> some View {
        if let artist = summary.topArtists.first {
            let songs = library.songs.filter { SmartMusicSelection.artistKey($0.artist) == artist.id }
            HStack(spacing: 16) {
                Group {
                    if songs.isEmpty {
                        Image(systemName: "music.mic").font(.title).foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.accentColor.opacity(0.15))
                    } else {
                        ArtistArtworkView(songs: Array(songs.prefix(4)))
                    }
                }
                .frame(width: 78, height: 78)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2.5))
                VStack(alignment: .leading, spacing: 4) {
                    Label("stats_top_artist", systemImage: "crown.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    Text(artist.name).font(.title3.bold()).lineLimit(2)
                    Text(SmartMusicFormatting.duration(artist.seconds) + " · " + String(format: EchoLocalization.string("stats_plays_count"), artist.plays))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .smartCard()
        }
    }

    private func topSongs(_ summary: ListeningWeek) -> some View {
        let maximum = summary.topSongs.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("smart_top_songs").font(.headline)
            ForEach(Array(summary.topSongs.enumerated()), id: \.element.id) { index, ranked in
                HStack(spacing: 12) {
                    rank(index)
                    Group {
                        if let song = library.song(withID: ranked.id) {
                            SongArtworkView(song: song, cornerRadius: 8)
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(.thinMaterial)
                                .overlay { Image(systemName: "music.note").foregroundStyle(.secondary) }
                        }
                    }
                    .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ranked.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(ranked.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        share(ranked.seconds / maximum)
                    }
                    Text(SmartMusicFormatting.duration(ranked.seconds))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .smartCard()
    }

    private func topArtists(_ summary: ListeningWeek) -> some View {
        let maximum = summary.topArtists.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 12) {
            Text("smart_top_artists").font(.headline)
            ForEach(Array(summary.topArtists.enumerated()), id: \.element.id) { index, artist in
                HStack(spacing: 12) {
                    rank(index)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(artist.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Text(SmartMusicFormatting.duration(artist.seconds))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        share(artist.seconds / maximum)
                    }
                }
            }
        }
        .smartCard()
    }

    private func history(_ report: Report) -> some View {
        let maximum = max(1, report.history.map(\.summary.seconds).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text(LocalizedStringKey("stats_history_\(kind.rawValue)")).font(.headline)
            if report.history.count <= 1 {
                Text("smart_history_unavailable").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(report.history, id: \.offset) { entry in
                Button { offset = entry.offset } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title(for: entry.offset))
                                .font(.subheadline.weight(entry.offset == offset ? .bold : .regular))
                            share(entry.summary.seconds / maximum, highlighted: entry.offset == offset)
                        }
                        Text(SmartMusicFormatting.duration(entry.summary.seconds))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(minWidth: 64, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .smartCard()
    }

    private func rank(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.system(.headline, design: .rounded).weight(.bold))
            .foregroundStyle(index == 0 ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: 24)
    }

    private func share(_ fraction: Double, highlighted: Bool = true) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08))
                Capsule().fill(Color.accentColor.opacity(highlighted ? 0.9 : 0.45))
                    .frame(width: max(4, geometry.size.width * min(1, max(0, fraction.isFinite ? fraction : 0))))
            }
        }
        .frame(height: 5)
    }
}
