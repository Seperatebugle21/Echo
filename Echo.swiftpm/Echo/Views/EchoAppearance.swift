import SwiftUI

struct EchoThemePalette: Codable, Equatable {
    var gradient = false
    var first = "182235"
    var second = "64478C"
    var direction = "diagonal"
    var whiteText = true
    var textScheme: ColorScheme { whiteText ? .dark : .light }
    var start: UnitPoint { direction == "horizontal" ? .leading : direction == "vertical" ? .top : .topLeading }
    var end: UnitPoint { direction == "horizontal" ? .trailing : direction == "vertical" ? .bottom : .bottomTrailing }
    var background: LinearGradient {
        LinearGradient(colors: [Color(echoHex: first), Color(echoHex: gradient ? second : first)], startPoint: start, endPoint: end)
    }
}

@MainActor @Observable final class EchoTheme {
    static let shared = EchoTheme()
    var accent: EchoAccentColor { didSet { defaults.set(accent.hex, forKey: EchoAccentColor.storageKey) } }
    /// The accent in use: the cover's color while "colors from the cover" is on, otherwise `accent`.
    var accentColor: Color {
        if accentFromArtwork, let dark = artworkPalette?.accentForDark, let light = artworkPalette?.accentForLight {
            return Color(uiColor: UIColor { traits in
                let rgb = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
            })
        }
        return Color(echoHex: accent.hex)
    }
    /// Takes the accent from the artwork of the song that is playing.
    var accentFromArtwork: Bool { didSet { defaults.set(accentFromArtwork, forKey: Self.accentFromArtworkKey) } }
    /// Also tints the app background with the artwork's colors.
    var backgroundFromArtwork: Bool { didSet { defaults.set(backgroundFromArtwork, forKey: Self.backgroundFromArtworkKey) } }
    /// Colors of the current song's artwork; nil when nothing plays or the artwork has none.
    private(set) var artworkPalette: ArtworkPalette?
    var usesArtworkColors: Bool { accentFromArtwork || backgroundFromArtwork }
    static let accentFromArtworkKey = "theme.accentFromArtwork"
    static let backgroundFromArtworkKey = "theme.backgroundFromArtwork"
    @ObservationIgnored private var artworkKey: String?
    @ObservationIgnored private var paletteCache: [String: ArtworkPalette?] = [:]
    @ObservationIgnored private var paletteOrder: [String] = []
    var mode: String { didSet { defaults.set(mode, forKey: "appearanceMode") } }
    /// The feel of the app: Standard, Hi-fi or Crate.
    var style: EchoStyle {
        didSet {
            defaults.set(style.rawValue, forKey: EchoStyle.storageKey)
            EchoDesign.applyNavigationAppearance(style)
        }
    }
    var darkStyle: String { didSet { defaults.set(darkStyle, forKey: "darkBackgroundStyle") } }
    var sharedPalette: EchoThemePalette { didSet { save() } }
    var light: EchoThemePalette { didSet { save() } }
    var dark: EchoThemePalette { didSet { save() } }
    var separatePalettes: Bool {
        didSet {
            if separatePalettes && !palettesInitialized {
                light = sharedPalette; dark = sharedPalette
                palettesInitialized = true
            }
            save()
        }
    }
    // Preserve the original shared settings and their API for existing installs.
    var gradient: Bool { get { sharedPalette.gradient } set { sharedPalette.gradient = newValue } }
    var first: String { get { sharedPalette.first } set { sharedPalette.first = newValue } }
    var second: String { get { sharedPalette.second } set { sharedPalette.second = newValue } }
    var direction: String { get { sharedPalette.direction } set { sharedPalette.direction = newValue } }
    var whiteText: Bool { get { sharedPalette.whiteText } set { sharedPalette.whiteText = newValue } }
    @ObservationIgnored private var palettesInitialized: Bool
    @ObservationIgnored private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accent = EchoAccentColor(hex: defaults.string(forKey: EchoAccentColor.storageKey) ?? EchoAccentColor.defaultHex)
        accentFromArtwork = defaults.bool(forKey: Self.accentFromArtworkKey)
        backgroundFromArtwork = defaults.bool(forKey: Self.backgroundFromArtworkKey)
        // Custom backgrounds were retired with the redesign; their installs follow the system.
        let storedMode = defaults.string(forKey: "appearanceMode") ?? "system"
        mode = ["system", "light", "dark"].contains(storedMode) ? storedMode : "system"
        style = EchoStyle(rawValue: defaults.string(forKey: EchoStyle.storageKey) ?? "") ?? .standard
        darkStyle = defaults.string(forKey: "darkBackgroundStyle") ?? "charcoal"
        let legacy = EchoThemePalette(gradient: defaults.bool(forKey: "theme.gradient"),
            first: defaults.string(forKey: "theme.first") ?? "182235",
            second: defaults.string(forKey: "theme.second") ?? "64478C",
            direction: defaults.string(forKey: "theme.direction") ?? "diagonal",
            whiteText: defaults.object(forKey: "theme.whiteText") as? Bool ?? true)
        sharedPalette = legacy
        light = defaults.data(forKey: "theme.light").flatMap { try? JSONDecoder().decode(EchoThemePalette.self, from: $0) } ?? legacy
        dark = defaults.data(forKey: "theme.dark").flatMap { try? JSONDecoder().decode(EchoThemePalette.self, from: $0) } ?? legacy
        separatePalettes = defaults.bool(forKey: "theme.separatePalettes")
        palettesInitialized = defaults.bool(forKey: "theme.palettesInitialized")
    }
    private func save() {
        defaults.set(gradient, forKey: "theme.gradient")
        defaults.set(first, forKey: "theme.first")
        defaults.set(second, forKey: "theme.second")
        defaults.set(direction, forKey: "theme.direction")
        defaults.set(whiteText, forKey: "theme.whiteText")
        defaults.set(try? JSONEncoder().encode(light), forKey: "theme.light")
        defaults.set(try? JSONEncoder().encode(dark), forKey: "theme.dark")
        defaults.set(separatePalettes, forKey: "theme.separatePalettes")
        defaults.set(palettesInitialized, forKey: "theme.palettesInitialized")
    }
    var colorScheme: ColorScheme? {
        switch mode { case "dark": .dark; case "light": .light; case "custom": separatePalettes ? nil : sharedPalette.textScheme; default: nil }
    }
    func palette(for systemScheme: ColorScheme) -> EchoThemePalette {
        separatePalettes ? (systemScheme == .dark ? dark : light) : sharedPalette
    }
    /// Follows the artwork of the song that is playing. `key` identifies the artwork
    /// (song and artwork revision); colors are computed once per key, off the main thread.
    func showArtwork(_ data: Data?, key: String?) {
        guard usesArtworkColors, let key, let data else {
            artworkKey = nil
            if artworkPalette != nil { artworkPalette = nil }
            return
        }
        guard key != artworkKey else { return }
        artworkKey = key
        if let cached = paletteCache[key] { artworkPalette = cached; return }
        Task.detached(priority: .utility) {
            let palette = ArtworkPalette.from(imageData: data)
            await MainActor.run {
                self.remember(palette, for: key)
                if self.artworkKey == key { self.artworkPalette = palette }
            }
        }
    }

    private func remember(_ palette: ArtworkPalette?, for key: String) {
        if paletteCache.updateValue(palette, forKey: key) == nil { paletteOrder.append(key) }
        while paletteOrder.count > 40 { paletteCache[paletteOrder.removeFirst()] = nil }
    }

    func setPalette(_ palette: EchoThemePalette, for systemScheme: ColorScheme) {
        if !separatePalettes { sharedPalette = palette }
        else if systemScheme == .dark { dark = palette }
        else { light = palette }
    }
}

private struct EchoSystemColorSchemeKey: EnvironmentKey {
    static let defaultValue = ColorScheme.light
}
extension EnvironmentValues {
    var echoSystemColorScheme: ColorScheme {
        get { self[EchoSystemColorSchemeKey.self] }
        set { self[EchoSystemColorSchemeKey.self] = newValue }
    }
}
/// Capture the presentation's scheme before applying the palette's text scheme.
private struct EchoThemeRootModifier: ViewModifier {
    @Environment(\.colorScheme) private var systemScheme
    private let theme = EchoTheme.shared
    func body(content: Content) -> some View {
        let tint = EchoDesign.tint()
        content
            .environment(\.echoSystemColorScheme, systemScheme)
            .preferredColorScheme(theme.colorScheme)
            .tint(tint)
            // Existing artwork uses Color.accentColor; keep it aligned with native controls.
            .accentColor(tint)
            .onAppear { EchoDesign.applyNavigationAppearance(theme.style) }
    }
}

extension Color {
    init(echoHex: String) {
        let value = UInt32(echoHex, radix: 16) ?? 0x182235
        self.init(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
    @MainActor var echoHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func channel(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", channel(r), channel(g), channel(b))
    }
}

/// The style's ground behind scroll views and lists. Standard keeps iOS's own backgrounds.
private struct EchoBackgroundModifier: ViewModifier {
    private let theme = EchoTheme.shared

    func body(content: Content) -> some View {
        let style = theme.style
        let wash = theme.backgroundFromArtwork
        content
            .scrollContentBackground(style == .standard ? .automatic : .hidden)
            .background {
                if style != .standard || wash {
                    ZStack(alignment: .top) {
                        EchoDesign.ground
                        if wash { EchoCoverWash(palette: theme.artworkPalette) }
                    }
                    .ignoresSafeArea()
                }
            }
    }
}

/// "Background from the cover": the top of a page takes on the colours of what is
/// playing and fades into the page's own ground well before the content gets busy.
/// Two of the cover's colours run across the top, softened for light mode and
/// deepened for dark (ArtworkPalette prepares both). One gradient layer, no blur, so
/// it costs nothing while scrolling; a new song blends over in under a second.
/// Lists and forms keep their own grouped ground, so Settings stays calm.
private struct EchoCoverWash: View {
    let palette: ArtworkPalette?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dark = colorScheme == .dark
        let colors = (dark ? palette?.darkBackground : palette?.lightBackground) ?? []
        let first = colors.first.map(Self.color) ?? .clear
        let second = colors.dropFirst().first.map(Self.color) ?? first
        LinearGradient(colors: [first, second], startPoint: .topLeading, endPoint: .topTrailing)
            .frame(height: 480)
            .mask {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.55), location: 0.4),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .opacity(dark ? 0.75 : 0.6)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: colors.map(\.hex))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private static func color(_ rgb: ArtworkPalette.RGB) -> Color {
        Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

struct ThemeSettingsView: View {
    /// Now Playing shows the cover across the top of the screen instead of as a card.
    static let fullCoverKey = "nowPlayingFullCover"
    @Bindable private var theme = EchoTheme.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                Picker("settings_appearance_title", selection: $theme.mode) {
                    Text("appearance_system").tag("system")
                    Text("appearance_light").tag("light")
                    Text("appearance_dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("appearance_mode_header")
            }
            Section {
                ForEach(EchoStyle.allCases) { style in
                    Button {
                        withAnimation(reduceMotion ? nil : EchoMotion.fluid) { theme.style = style }
                    } label: {
                        EchoStyleRow(style: style, selected: theme.style == style)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme.style == style ? .isSelected : [])
                    .accessibilityIdentifier("style-\(style.rawValue)")
                }
            } header: {
                Text("style_header")
            } footer: {
                Text("style_footer")
            }
            Section {
                Toggle("customization_artwork_background", isOn: $theme.backgroundFromArtwork)
                    .accessibilityIdentifier("background-from-artwork")
                    .onChange(of: theme.backgroundFromArtwork) { AudioPlayerManager.shared.updateThemeArtwork() }
            } footer: {
                Text("customization_artwork_background_detail")
            }
        }
        .echoBackground()
        .navigationTitle("settings_appearance_title")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row that shows what a style looks like: its ground, a cover, its title type and its progress scale.
struct EchoStyleRow: View {
    let style: EchoStyle
    let selected: Bool

    var body: some View {
        HStack(spacing: 14) {
            EchoStyleSwatch(style: style)
                .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 4) {
                Text(style.titleKey).font(.headline)
                Text(style.detailKey).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

/// A small, fixed drawing of a style, independent of the style in use.
struct EchoStyleSwatch: View {
    let style: EchoStyle

    var body: some View {
        let ground: Color = switch style {
        case .standard: .echoDynamic(light: 0xFFFFFF, dark: 0x000000)
        case .hifi: .echoDynamic(light: 0xECEDEE, dark: 0x121212)
        case .crate: Color(echoHex: "D9411F")
        }
        let signal: Color = switch style {
        case .standard: Color(echoHex: EchoTheme.shared.accent.hex)
        case .hifi: Color(echoHex: "F2B705")
        case .crate: .white
        }
        let radius: CGFloat = switch style { case .standard: 14; case .hifi: 8; case .crate: 3 }
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ground)
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: style == .standard ? 5 : style == .hifi ? 2 : 0, style: .continuous)
                    .fill(LinearGradient(colors: [Color(echoHex: "2D5B6B"), Color(echoHex: "D8AE4A")],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 38, height: 38)
                Text(verbatim: "Aa")
                    .font(style == .crate ? Font.system(size: 18, weight: .black).width(.compressed)
                          : Font.system(size: 16, weight: style == .hifi ? .semibold : .bold))
                    .foregroundStyle(style == .crate ? Color.white : Color.primary)
                switch style {
                case .standard:
                    Capsule().fill(signal).frame(height: 4)
                case .hifi:
                    HStack(spacing: 2.5) {
                        ForEach(0..<14, id: \.self) { index in
                            Rectangle().fill(index < 8 ? Color.primary : Color.primary.opacity(0.25))
                                .frame(width: 1, height: index % 5 == 0 ? 8 : 5)
                        }
                    }
                    .overlay(alignment: .leading) { Rectangle().fill(signal).frame(width: 2, height: 10).offset(x: 28) }
                case .crate:
                    Rectangle().fill(signal).frame(height: 6)
                }
            }
            .padding(10)
        }
        .overlay {
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    func echoBackground() -> some View { modifier(EchoBackgroundModifier()) }
    func echoThemeRoot() -> some View { modifier(EchoThemeRootModifier()) }
}
