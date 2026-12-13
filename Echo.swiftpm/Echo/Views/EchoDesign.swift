import SwiftUI
import UIKit

// MARK: - Style

/// The feel of the whole app. A style changes type, palette, density and one
/// signature move; it never changes layout, navigation or controls.
enum EchoStyle: String, CaseIterable, Identifiable, Sendable {
    /// Quiet native chrome: the covers carry the colour.
    case standard
    /// A calm graphite and grey body with one signal yellow and a tick scale.
    case hifi
    /// Each section in its own printed-sleeve ink, compressed titles, shelves that flip like records.
    case crate

    static let storageKey = "appearanceStyle"
    var id: String { rawValue }
    var titleKey: LocalizedStringKey { LocalizedStringKey("style_" + rawValue) }
    var detailKey: LocalizedStringKey { LocalizedStringKey("style_" + rawValue + "_detail") }
}

// MARK: - Tokens

/// Echo's design tokens, resolved for the style in use. Colors are dynamic and
/// follow light and dark on their own.
@MainActor
enum EchoDesign {
    static var style: EchoStyle { EchoTheme.shared.style }

    // Spacing: one rhythm everywhere. More space above a heading than below it.
    static let gutter: CGFloat = 20
    static let sectionSpacing: CGFloat = 34
    static let headingGap: CGFloat = 12

    /// The page behind everything.
    static var ground: Color {
        switch style {
        case .standard: Color(uiColor: .systemBackground)
        case .hifi: .echoDynamic(light: 0xECEDEE, dark: 0x121212)
        case .crate: .echoDynamic(light: 0xF2F2F2, dark: 0x0E0E0E)
        }
    }

    /// Cards, tiles and grouped blocks that sit on the ground.
    static var surface: Color {
        switch style {
        case .standard: .echoDynamic(light: 0xF2F2F5, dark: 0x1A1A1C)
        case .hifi: .echoDynamic(light: 0xFAFAFA, dark: 0x1E1E1E)
        case .crate: .echoDynamic(light: 0xFFFFFF, dark: 0x1A1A1A)
        }
    }

    /// A second, quieter layer inside a surface (pressed rows, track backgrounds).
    static var surfaceSunken: Color {
        switch style {
        case .standard: .echoDynamic(light: 0xE6E6EB, dark: 0x2A2A2D)
        case .hifi: .echoDynamic(light: 0xDFE0E2, dark: 0x2B2B2B)
        case .crate: .echoDynamic(light: 0xE4E4E4, dark: 0x2A2A2A)
        }
    }

    /// Hi-fi draws precise hairline edges; the others let surfaces sit on tone alone.
    static var surfaceEdge: Color? {
        style == .hifi ? .echoDynamic(light: 0xD3D4D7, dark: 0x2F2F2F) : nil
    }

    /// The fill of the one primary action on a screen.
    static func signal(_ tab: AppTab? = nil) -> Color {
        switch style {
        case .standard: EchoTheme.shared.accentColor
        case .hifi: Color(echoHex: "F2B705")
        case .crate: ink(for: tab ?? .home)
        }
    }

    /// Text and glyphs drawn on the signal fill.
    static var onSignal: Color {
        switch style {
        case .standard:
            EchoTheme.shared.accentFromArtwork || EchoTheme.shared.accent.usesWhiteForeground ? .white : .black
        case .hifi: Color(echoHex: "1A1A1A")
        case .crate: .white
        }
    }

    /// The tint for text buttons, toggles, selection and the playing state.
    static func tint(_ tab: AppTab? = nil) -> Color {
        switch style {
        case .standard: EchoTheme.shared.accentColor
        case .hifi: .echoDynamic(light: 0x8A6200, dark: 0xF2B705)
        case .crate: ink(for: tab ?? .home, forText: true)
        }
    }

    /// Crate's printed-sleeve ink for each section.
    static func ink(for tab: AppTab, forText: Bool = false) -> Color {
        let pair: (UInt32, UInt32)
        switch tab {
        case .home: pair = (0xD9411F, 0xFF6A45)
        case .library, .songs, .playlists: pair = (0x2550CC, 0x6E92FF)
        case .podcasts: pair = (0x0F7F52, 0x3FCB8E)
        case .fetch: pair = (0x9A6400, 0xF0B43C)
        case .search: pair = (0x6A3ACB, 0xA987FF)
        case .favorites: pair = (0xC4305E, 0xFF6F9A)
        case .social: pair = (0x0A7898, 0x45C2E6)
        case .settings: pair = (0x3A3A3C, 0xC7C7CC)
        }
        // Filled buttons keep the deep ink in dark mode so white text stays legible.
        return forText ? .echoDynamic(light: pair.0, dark: pair.1) : .echoDynamic(light: pair.0, dark: pair.0)
    }

    // MARK: Shape

    /// Cover corners for the style; callers pass the radius they would like at that size.
    static func artworkRadius(_ requested: CGFloat) -> CGFloat {
        guard requested > 0 else { return 0 }
        switch style {
        case .standard: return max(4, min(requested * 0.62, 10))
        case .hifi: return min(requested, 3)
        case .crate: return min(requested, 1.5)
        }
    }

    /// Card corners for the style.
    static func cornerRadius(_ requested: CGFloat) -> CGFloat {
        switch style {
        case .standard: min(requested, 20)
        case .hifi: min(requested, 10)
        case .crate: min(requested, 4)
        }
    }

    // MARK: Type

    /// Big page titles drawn by Echo itself (Home's greeting, page headers).
    static func displayFont(_ textStyle: Font.TextStyle = .largeTitle) -> Font {
        switch style {
        case .standard: .system(textStyle, weight: .bold)
        case .hifi: .system(textStyle, weight: .semibold)
        case .crate: .system(textStyle, weight: .black).width(.compressed)
        }
    }

    /// Section headings on Home, Library and detail pages.
    static var sectionFont: Font {
        switch style {
        case .standard: .title2.weight(.bold)
        case .hifi: .title3.weight(.semibold)
        case .crate: .system(.title2, weight: .heavy).width(.condensed)
        }
    }

    /// Rows in index lists such as Library and Settings shortcuts.
    static var rowTitleFont: Font {
        switch style {
        case .standard: .title3
        case .hifi: .body
        case .crate: .system(.title3, weight: .bold).width(.condensed)
        }
    }

    /// Titles of covers in rails and grids.
    static var tileTitleFont: Font {
        switch style {
        case .standard: .subheadline.weight(.medium)
        case .hifi: .subheadline
        case .crate: .subheadline.weight(.semibold)
        }
    }

    /// Installs navigation bar fonts for the style. New bars pick them up.
    static func applyNavigationAppearance(_ style: EchoStyle) {
        let large: UIFont
        let inline: UIFont
        switch style {
        case .standard:
            large = UIFont.systemFont(ofSize: 34, weight: .bold)
            inline = UIFont.systemFont(ofSize: 17, weight: .semibold)
        case .hifi:
            large = UIFont.systemFont(ofSize: 32, weight: .semibold)
            inline = UIFont.systemFont(ofSize: 17, weight: .medium)
        case .crate:
            large = UIFont.systemFont(ofSize: 38, weight: .black, width: .compressed)
            inline = UIFont.systemFont(ofSize: 18, weight: .heavy, width: .condensed)
        }
        let appearance = UINavigationBar.appearance()
        var largeAttributes = appearance.largeTitleTextAttributes ?? [:]
        largeAttributes[.font] = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)
        appearance.largeTitleTextAttributes = largeAttributes
        var inlineAttributes = appearance.titleTextAttributes ?? [:]
        inlineAttributes[.font] = UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)
        appearance.titleTextAttributes = inlineAttributes
    }
}

extension Color {
    /// A color that resolves to `light` or `dark` with the interface style.
    static func echoDynamic(light: UInt32, dark: UInt32) -> Color {
        func color(_ value: UInt32) -> UIColor {
            UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                    blue: CGFloat(value & 255) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }
}

// MARK: - Surfaces

/// A solid card in the style's surface color. Glass stays on the navigation layer.
private struct EchoSurfaceModifier: ViewModifier {
    let radius: CGFloat
    let fill: Color?
    private let theme = EchoTheme.shared

    func body(content: Content) -> some View {
        let _ = theme.style
        let shape = RoundedRectangle(cornerRadius: EchoDesign.cornerRadius(radius), style: .continuous)
        content
            .background(fill ?? EchoDesign.surface, in: shape)
            .overlay {
                if let edge = EchoDesign.surfaceEdge {
                    shape.strokeBorder(edge, lineWidth: 0.5)
                }
            }
    }
}

extension View {
    /// Places the view on a solid style surface with style corners.
    func echoSurface(_ radius: CGFloat = 16, fill: Color? = nil) -> some View {
        modifier(EchoSurfaceModifier(radius: radius, fill: fill))
    }
}

// MARK: - Section headings

/// A section heading in the style's section font, with an optional chevron link look.
struct EchoSectionHeading: View {
    let title: LocalizedStringKey
    var showsChevron = false
    private let theme = EchoTheme.shared

    var body: some View {
        let _ = theme.style
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
                .font(EchoDesign.sectionFont)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if showsChevron {
                Image(systemName: "chevron.forward")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Primary action

/// The one primary action on a screen: Play, Shuffle, Download.
struct EchoPrimaryButtonStyle: ButtonStyle {
    var prominent = true
    var tab: AppTab?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let theme = EchoTheme.shared

    func makeBody(configuration: Configuration) -> some View {
        let _ = theme.style
        let radius: CGFloat = theme.style == .crate ? 4 : theme.style == .hifi ? 10 : 14
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(theme.style == .crate ? .body.weight(.heavy).width(.condensed) : .body.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(prominent ? EchoDesign.onSignal : EchoDesign.tint(tab))
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .frame(maxWidth: .infinity)
            .background(prominent ? EchoDesign.signal(tab) : EchoDesign.surface, in: shape)
            .overlay {
                if !prominent, let edge = EchoDesign.surfaceEdge { shape.strokeBorder(edge, lineWidth: 0.5) }
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : EchoMotion.snappy, value: configuration.isPressed)
            .contentShape(shape)
    }
}

// MARK: - Signature: the progress scale

/// Playback position, volume and download progress in the style's signature form:
/// a capsule (Standard), a fine tick scale like a radio dial (Hi-fi), or a printed
/// bar with square ends (Crate). Drawn in one Canvas, so it costs one layer.
struct EchoProgressScale: View {
    /// 0...1
    let value: Double
    var active = false
    var fill: Color = .primary
    var track: Color = .primary.opacity(0.18)
    private let theme = EchoTheme.shared

    var body: some View {
        let style = theme.style
        let clamped = min(1, max(0, value.isFinite ? value : 0))
        Canvas { context, size in
            switch style {
            case .standard:
                let height = active ? size.height : min(size.height, 5)
                let rect = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: height / 2), with: .color(track))
                var filled = rect
                filled.size.width = max(height, size.width * clamped)
                context.fill(Path(roundedRect: filled, cornerRadius: height / 2), with: .color(fill))
            case .hifi:
                let spacing: CGFloat = 4
                let count = max(2, Int(size.width / spacing))
                let step = size.width / CGFloat(count - 1)
                let reached = Int((Double(count - 1) * clamped).rounded())
                for index in 0..<count {
                    let major = index % 10 == 0
                    let tick = major ? size.height : size.height * (active ? 0.72 : 0.55)
                    let x = min(size.width - 1, CGFloat(index) * step)
                    let rect = CGRect(x: x, y: (size.height - tick) / 2, width: major ? 1.5 : 1, height: tick)
                    context.fill(Path(rect), with: .color(index <= reached ? fill : track))
                }
                // The needle: where playback is now.
                let needleX = min(size.width - 2, max(0, size.width * clamped - 1))
                context.fill(Path(CGRect(x: needleX, y: 0, width: 2, height: size.height)),
                             with: .color(Color(echoHex: "F2B705")))
            case .crate:
                let height = active ? size.height : min(size.height, 7)
                let rect = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
                context.fill(Path(rect), with: .color(track))
                var filled = rect
                filled.size.width = size.width * clamped
                context.fill(Path(filled), with: .color(fill))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Playing indicator

/// Marks the row of the song that is playing.
struct EchoPlayingIndicator: View {
    let isPlaying: Bool
    var color: Color = .accentColor

    var body: some View {
        Image(systemName: "waveform")
            .font(.subheadline.weight(.semibold))
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating, isActive: isPlaying)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
