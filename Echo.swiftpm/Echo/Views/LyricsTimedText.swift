import SwiftUI

// ============================================================
// MARK: - Timed lyrics
// ============================================================
//
// LRC lines, and enhanced LRC word times as Apple Music lyrics carry them:
//
//     [00:12.34]v1:<00:12.34>We <00:12.60>are<00:13.00>
//     [bg:<00:12.80>(ooh)<00:13.40>]
//
// A word follows its start time; a time with no word after it ends the word
// before it. `v1:`/`v2:` name the singer, `[bg:…]` holds background vocals.

struct LyricLine: Identifiable {
    let id = UUID()
    let time: Double
    let text: String
    /// When the last word ends, for word-timed lines.
    var end: Double? = nil
    /// The line's words with their times; empty without word timing.
    var words: [LyricWord] = []
    /// Background vocals sung with this line.
    var background: LyricBackground? = nil
    /// The singer: 0 for the first, 1 for the second, 2 for a group.
    var voice: Int? = nil

    /// A duet's second singer, set on the other side as in Apple Music.
    var isTrailing: Bool { voice == 1 }
}

struct LyricWord: Equatable {
    let time: Double
    var end: Double
    /// The word without the space around it.
    let text: String
    /// Whether a space separates it from the word before.
    var spaceBefore = false
    /// Whether a line may wrap before this word.
    var breakBefore = true

    func shifted(by seconds: Double) -> LyricWord {
        guard seconds != 0 else { return self }
        return LyricWord(time: time + seconds, end: end + seconds, text: text,
                         spaceBefore: spaceBefore, breakBefore: breakBefore)
    }
}

struct LyricBackground {
    let text: String
    var words: [LyricWord] = []
}

enum LyricsParser {

    private static let lineTime = try! NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordTime = try! NSRegularExpression(
        pattern: #"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#)
    private static let voicePrefix = try! NSRegularExpression(
        pattern: #"^((?:\s*<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>)*)\s*v([1-9]\d?):[ \t]*"#,
        options: .caseInsensitive)
    private static let idTag = try! NSRegularExpression(
        pattern: #"^\[([A-Za-z][\w-]*):(.*)\]$"#)

    private struct Row {
        var time: Double
        var text: String
        var words: [LyricWord]
        var explicitEnd: Bool
        var voice: Int?
        var background: LyricBackground?
    }

    static func lines(from source: String) -> [LyricLine] {
        var rows: [Row] = []
        var offset = 0.0

        for raw in source.components(separatedBy: .newlines) {
            var line = raw.replacingOccurrences(of: "\u{2800}", with: " ")
                .trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            var isBackground = false
            if line.lowercased().hasPrefix("[bg:"), line.hasSuffix("]") {
                line = String(line.dropFirst(4).dropLast()).trimmingCharacters(in: .whitespaces)
                isBackground = true
            } else if let tag = idTag.firstMatch(in: line, range: line.fullRange) {
                // [ar:…], [offset:…], [x-…:…] and other tags.
                if line.substring(tag.range(at: 1))?.lowercased() == "offset",
                   let value = Double(line.substring(tag.range(at: 2))?.trimmingCharacters(in: .whitespaces) ?? "") {
                    offset = value / 1000
                }
                continue
            }

            let times = lineTime.matches(in: line, range: line.fullRange)
            let contentStart = times.last.map { $0.range.location + $0.range.length } ?? 0
            let rawContent = (line as NSString).substring(from: contentStart)
            let (content, voice) = vocal(rawContent)
            let (words, closed) = parseWords(content)
            let text = clean(content)

            if isBackground {
                // Background vocals belong to the line they are sung with.
                guard !text.isEmpty, !rows.isEmpty else { continue }
                rows[rows.count - 1].background = LyricBackground(text: text, words: words)
                continue
            }
            guard !times.isEmpty else { continue }

            let first = time(times[0], in: line) ?? 0
            for match in times {
                guard let start = time(match, in: line) else { continue }
                // A repeated line moves its word times with it.
                let shift = start - first
                rows.append(Row(
                    time: start,
                    text: text,
                    words: words.map { $0.shifted(by: shift) },
                    explicitEnd: closed,
                    voice: voice,
                    background: nil
                ))
            }
        }

        rows.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        for (index, row) in rows.enumerated() {
            let next = index + 1 < rows.count ? rows[index + 1].time : nil
            var words = row.words
            if let last = words.indices.last, !row.explicitEnd {
                // An open last word lasts until the next line, at most a few seconds.
                words[last].end = max(words[last].time + 0.3, min(next ?? .infinity, words[last].time + 3))
            }
            var background = row.background
            if var sung = background, let last = sung.words.indices.last, sung.words[last].end <= sung.words[last].time {
                sung.words[last].end = sung.words[last].time + 1
                background = sung
            }
            let line = LyricLine(
                time: row.time - offset,
                text: row.text,
                end: words.last.map { $0.end - offset },
                words: words.map { $0.shifted(by: -offset) },
                background: background.map { sung in
                    LyricBackground(text: sung.text, words: sung.words.map { $0.shifted(by: -offset) })
                },
                voice: row.voice
            )
            lines.append(line)

            // A long instrumental break after a word-timed line breathes, as in Apple Music.
            if let end = line.end, let next, !row.text.isEmpty,
               index + 1 < rows.count, !rows[index + 1].text.isEmpty,
               next - offset - end >= 6 {
                lines.append(LyricLine(time: end + 0.4, text: ""))
            }
        }
        return lines
    }

    // MARK: Pieces

    /// The singer prefix ("v2:") removed, with the singer.
    private static func vocal(_ content: String) -> (String, Int?) {
        guard let match = voicePrefix.firstMatch(in: content, range: content.fullRange),
              let number = content.substring(match.range(at: 2)).flatMap(Int.init) else {
            return (content, nil)
        }
        let leading = (content.substring(match.range(at: 1)) ?? "").filter { !$0.isWhitespace }
        let rest = (content as NSString).substring(from: match.range.location + match.range.length)
        return (leading + rest, number == 3 ? 2 : number - 1)
    }

    private static func clean(_ content: String) -> String {
        wordTime.stringByReplacingMatches(in: content, range: content.fullRange, withTemplate: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The words of enhanced LRC content, and whether the last one has an end time.
    private static func parseWords(_ content: String) -> ([LyricWord], Bool) {
        let matches = wordTime.matches(in: content, range: content.fullRange)
        guard !matches.isEmpty else { return ([], false) }
        let text = content as NSString

        // Raw pieces: start time and the text up to the next time.
        var pieces: [(time: Double, text: String, end: Double?)] = []
        for (index, match) in matches.enumerated() {
            guard let start = time(match, in: content) else { continue }
            let from = match.range.location + match.range.length
            let to = index + 1 < matches.count ? matches[index + 1].range.location : text.length
            let piece = text.substring(with: NSRange(location: from, length: max(0, to - from)))
            if piece.trimmingCharacters(in: .whitespaces).isEmpty {
                // A closing time, maybe before the space between words.
                if let last = pieces.indices.last {
                    if pieces[last].end == nil, start >= pieces[last].time { pieces[last].end = start }
                    pieces[last].text += piece
                }
                continue
            }
            pieces.append((start, piece, nil))
        }

        var words: [LyricWord] = []
        var pendingSpace = false
        for (index, piece) in pieces.enumerated() {
            let trimmed = piece.text.trimmingCharacters(in: .whitespaces)
            let spaceBefore = pendingSpace || piece.text.first?.isWhitespace == true
            let end = piece.end ?? (index + 1 < pieces.count ? pieces[index + 1].time : piece.time)
            let previous = words.last?.text.last
            words.append(LyricWord(
                time: piece.time,
                end: max(end, piece.time),
                text: trimmed,
                spaceBefore: !words.isEmpty && spaceBefore,
                breakBefore: words.isEmpty || spaceBefore
                    || previous.map(isIdeographic) == true || trimmed.first.map(isIdeographic) == true
            ))
            pendingSpace = piece.text.last?.isWhitespace == true
        }
        return (words, pieces.last?.end != nil)
    }

    /// Scripts written without spaces, where a line may wrap between any two words.
    private static func isIdeographic(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar)
            || (0xF900...0xFAFF).contains(scalar) || (0x20000...0x2FFFF).contains(scalar)
    }

    private static func time(_ match: NSTextCheckingResult, in text: String) -> Double? {
        guard let minutes = text.substring(match.range(at: 1)).flatMap(Double.init),
              let seconds = text.substring(match.range(at: 2)).flatMap(Double.init) else { return nil }
        var fraction = 0.0
        if let digits = text.substring(match.range(at: 3)), !digits.isEmpty {
            let padded = String((digits + "000").prefix(3))
            fraction = (Double(padded) ?? 0) / 1000
        }
        return minutes * 60 + seconds + fraction
    }
}

private extension String {
    var fullRange: NSRange { NSRange(location: 0, length: (self as NSString).length) }

    func substring(_ range: NSRange) -> String? {
        guard range.location != NSNotFound else { return nil }
        return (self as NSString).substring(with: range)
    }
}

/// Remembers the parsed lines of the last lyrics text.
///
/// Lyrics are parsed off the main thread as soon as they arrive (`prepare`), so
/// opening the lyrics never has to run the regular expressions in the middle of
/// the cover's morph. A body that asks before that finished parses right away.
@MainActor
final class LyricsParseCache {
    static let shared = LyricsParseCache()
    private var source: String?
    private var parsed: [LyricLine] = []
    private var preparing: String?

    func lines(for synced: String?) -> [LyricLine] {
        guard let synced else { return [] }
        // Identity first: the same String storage is compared without reading it.
        if source == synced { return parsed }
        source = synced
        parsed = LyricsParser.lines(from: synced)
        return parsed
    }

    /// Parses new lyrics in the background, ready for the next time they are shown.
    /// Callable from anywhere: the player is not tied to the main actor.
    nonisolated static func prepare(_ synced: String?) {
        guard let synced else { return }
        Task { @MainActor in shared.prepare(synced) }
    }

    private func prepare(_ synced: String) {
        guard synced != source, synced != preparing else { return }
        preparing = synced
        Task.detached(priority: .utility) {
            let lines = LyricsParser.lines(from: synced)
            await MainActor.run {
                let cache = LyricsParseCache.shared
                if cache.preparing == synced { cache.preparing = nil }
                guard cache.source != synced else { return }
                cache.source = synced
                cache.parsed = lines
            }
        }
    }
}


// ============================================================
// MARK: - Word by word
// ============================================================

/// A word-timed line: the sung line fills word by word, as in Apple Music.
/// Only the sung line follows the playback clock, at the display's frame rate.
struct LyricsWordLine: View {
    let line: LyricLine
    let size: CGFloat
    let isCurrent: Bool

    @Environment(AudioPlayerManager.self) private var audioPlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isCurrent {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !audioPlayer.isPlaying)) { context in
                    content(at: audioPlayer.livePlaybackTime(at: context.date))
                }
            } else {
                content(at: nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [line.text, line.background?.text].compactMap { $0 }.joined(separator: " ")))
    }

    private func content(at now: Double?) -> some View {
        VStack(alignment: line.isTrailing ? .trailing : .leading, spacing: size * 0.16) {
            words(line.words, font: .system(size: size, weight: .bold), now: now, lift: size * 0.06)
            if let background = line.background {
                Group {
                    if background.words.isEmpty {
                        Text(background.text)
                            .font(.system(size: size * 0.62, weight: .semibold))
                            .multilineTextAlignment(line.isTrailing ? .trailing : .leading)
                    } else {
                        words(background.words, font: .system(size: size * 0.62, weight: .semibold),
                              now: now, lift: size * 0.04)
                    }
                }
                .opacity(0.85)
            }
        }
    }

    private func words(_ words: [LyricWord], font: Font, now: Double?, lift: CGFloat) -> some View {
        LyricsWordFlow(trailing: line.isTrailing, space: size * 0.27, rowSpacing: size * 0.12) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                LyricsSungWord(
                    text: word.text,
                    font: font,
                    progress: now.map { progress(of: word, at: $0) },
                    long: word.end - word.time >= 1,
                    lift: reduceMotion ? 0 : lift
                )
                .layoutValue(key: LyricsWordSpace.self, value: word.spaceBefore)
                .layoutValue(key: LyricsWordBreak.self, value: word.breakBefore)
            }
        }
    }

    private func progress(of word: LyricWord, at time: Double) -> Double {
        // A touch early, so a word lights up as it is sung rather than after.
        let now = time + 0.05
        guard now > word.time else { return 0 }
        let length = max(word.end - word.time, 0.08)
        return min(1, (now - word.time) / length)
    }
}

/// One word; while sung, bright white sweeps across it with a soft edge.
private struct LyricsSungWord: View {
    let text: String
    let font: Font
    /// Nil on lines that are not being sung.
    let progress: Double?
    /// Held words glow and swell a little while they last.
    let long: Bool
    let lift: CGFloat

    var body: some View {
        let label = Text(text).font(font)
        if let progress {
            let eased = progress * progress * (3 - 2 * progress)
            let glow = long ? sin(progress * .pi) : 0
            label
                .overlay {
                    if progress > 0 {
                        label
                            .foregroundStyle(.white)
                            .mask { LyricsFillMask(progress: progress) }
                            .shadow(color: .white.opacity(0.5 * glow), radius: 9 * glow)
                    }
                }
                .scaleEffect(1 + 0.04 * glow, anchor: .bottom)
                .offset(y: -lift * eased)
        } else {
            label
        }
    }
}

/// Bright from the leading edge up to the sung point, fading over a short edge.
private struct LyricsFillMask: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let feather = min(max(width * 0.5, 10), 26)
            let total = width + feather
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: width / total),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: total)
            .offset(x: (progress - 1) * total)
        }
    }
}

private struct LyricsWordSpace: LayoutValueKey {
    static let defaultValue = false
}

private struct LyricsWordBreak: LayoutValueKey {
    static let defaultValue = true
}

/// Lays words out like wrapped text, keeping the parts of a word together.
private struct LyricsWordFlow: Layout {
    var trailing = false
    var space: CGFloat
    var rowSpacing: CGFloat

    private struct Row {
        var items: [(index: Int, x: CGFloat)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Each word is measured once per layout pass, not again for every row and placement.
    struct Cache {
        var sizes: [CGSize]
        var rows: (width: CGFloat, rows: [Row])?
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews, cache: &cache)
        let height = rows.reduce(0) { $0 + $1.height } + rowSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let rows = arrange(width: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for row in rows {
            let shift = trailing ? bounds.width - row.width : 0
            for item in row.items {
                let size = cache.sizes[item.index]
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + shift + item.x, y: y + row.height - size.height),
                    anchor: .topLeading,
                    proposal: .unspecified
                )
            }
            y += row.height + rowSpacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Row] {
        if let known = cache.rows, known.width == width { return known.rows }
        let rows = arrange(width: width, subviews: subviews, sizes: cache.sizes)
        cache.rows = (width, rows)
        return rows
    }

    private func arrange(width: CGFloat, subviews: Subviews, sizes: [CGSize]) -> [Row] {
        let limit = width + 0.5
        let gaps = subviews.map { $0[LyricsWordSpace.self] ? space : 0 }

        // Words that may not be split across rows.
        var groups: [[Int]] = []
        for index in subviews.indices {
            if groups.isEmpty || subviews[index][LyricsWordBreak.self] {
                groups.append([index])
            } else {
                groups[groups.count - 1].append(index)
            }
        }

        var rows = [Row()]
        func place(_ index: Int) {
            var row = rows.removeLast()
            let x = row.items.isEmpty ? 0 : row.width + gaps[index]
            row.items.append((index, x))
            row.width = x + sizes[index].width
            row.height = max(row.height, sizes[index].height)
            rows.append(row)
        }
        for group in groups {
            let groupWidth = group.enumerated().reduce(0) { total, entry in
                total + sizes[entry.element].width + (entry.offset == 0 ? 0 : gaps[entry.element])
            }
            if let row = rows.last, !row.items.isEmpty, row.width + gaps[group[0]] + groupWidth > limit {
                rows.append(Row())
            }
            for index in group {
                // Only a word wider than the whole line is split.
                if groupWidth > limit, let row = rows.last, !row.items.isEmpty,
                   row.width + gaps[index] + sizes[index].width > limit {
                    rows.append(Row())
                }
                place(index)
            }
        }
        return rows.filter { !$0.items.isEmpty }
    }
}
