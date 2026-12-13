import SwiftUI

struct AppCustomizationSettingsView: View {
    @AppStorage(HomeConfiguration.storageKey) private var storedHome = ""
    @AppStorage(TabBarConfiguration.storageKey) private var storedTabs = ""
    @AppStorage(ThemeSettingsView.fullCoverKey) private var fullCover = false
    @AppStorage(MotionArtworkLibrary.enabledKey) private var motionArtwork = true
    @AppStorage(EchoHaptics.key) private var hapticsLevel = "limited"
    @Bindable private var theme = EchoTheme.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var home: HomeConfiguration { .decode(storedHome) }
    private var tabs: TabBarConfiguration { .decode(storedTabs) }

    private var modeTitle: LocalizedStringKey {
        switch theme.mode {
        case "light": "appearance_light"
        case "dark": "appearance_dark"
        default: "appearance_system"
        }
    }

    var body: some View {
        Form {
            Section {
                EchoStylePicker(selection: $theme.style)
                    .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                NavigationLink { ThemeSettingsView() } label: {
                    LabeledContent("settings_appearance_title") { Text(modeTitle) }
                }
                .accessibilityIdentifier("customization-appearance")
            } header: {
                Text("style_header")
            } footer: {
                Text("customization_appearance_detail")
            }

            Section {
                AppIconPanel()
            } header: {
                Text("app_icon_title")
            } footer: {
                Text("app_icon_detail")
            }

            if theme.style == .standard {
                AccentColorPanel()
            }

            Section {
                Toggle(isOn: $fullCover) {
                    Text("appearance_full_cover")
                    Text("appearance_full_cover_detail")
                }
                Toggle(isOn: $motionArtwork) {
                    Text("appearance_motion_artwork")
                    Text("appearance_motion_artwork_detail")
                }
            } header: {
                Text("appearance_now_playing_section")
            }

            Section {
                Picker("haptics_title", selection: $hapticsLevel) {
                    Text("haptics_full").tag("full")
                    Text("haptics_limited").tag("limited")
                    Text("haptics_off").tag("off")
                }
            } footer: {
                Text("haptics_detail")
            }

            Section {
                NavigationLink { HomeSettingsView() } label: {
                    LabeledContent {
                        Text("customization_home_count \(home.sections.count)")
                    } label: {
                        Text("home_customization_title")
                        Text("customization_home_detail")
                    }
                }
                .accessibilityIdentifier("customization-home")
                NavigationLink { TabBarSettingsView() } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("settingsview_tab_bar")
                            Text("settingsview_tab_bar_detail").font(.subheadline).foregroundStyle(.secondary)
                        }
                        CustomizationTabsPreview(configuration: tabs)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("customization-tabs")
            } header: {
                Text("customization_layout_title")
            } footer: {
                Text("customization_saved_detail")
            }
        }
        .echoBackground()
        .navigationTitle("settings_app_customization")
        .navigationBarTitleDisplayMode(.large)
    }
}

/// The three styles side by side, each drawn as itself. Used in onboarding and in App customization.
struct EchoStylePicker: View {
    @Binding var selection: EchoStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            ForEach(EchoStyle.allCases) { style in
                let selected = selection == style
                Button {
                    withAnimation(reduceMotion ? nil : EchoMotion.fluid) { selection = style }
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        EchoStyleSwatch(style: style)
                            .frame(height: 100)
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.12),
                                                  lineWidth: selected ? 2 : 0.5)
                            }
                        Text(style.titleKey)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.leading, 3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(style.titleKey))
                .accessibilityHint(Text(style.detailKey))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("style-tile-\(style.rawValue)")
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

private struct AccentColorPanel: View {
    @Bindable private var theme = EchoTheme.shared
    private var colorBinding: Binding<Color> {
        Binding(get: { Color(echoHex: theme.accent.hex) }, set: {
            theme.accent = EchoAccentColor(hex: $0.echoHex)
            theme.accentFromArtwork = false
        })
    }
    var body: some View {
        Section {
            Toggle(isOn: $theme.accentFromArtwork) {
                Text("customization_artwork_colors")
                Text("customization_artwork_colors_detail")
            }
            .accessibilityIdentifier("accent-from-artwork")
            .onChange(of: theme.accentFromArtwork) { AudioPlayerManager.shared.updateThemeArtwork() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 12) {
                ForEach(EchoAccentPreset.allCases) { preset in
                    let selected = !theme.accentFromArtwork && theme.accent == preset.color
                    Button { theme.accent = preset.color; theme.accentFromArtwork = false } label: {
                        Circle().fill(Color(echoHex: preset.color.hex))
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.subheadline.bold())
                                        .foregroundStyle(preset.color.usesWhiteForeground ? Color.white : .black)
                                }
                            }
                            .padding(4)
                            .overlay { Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 2) }
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(HomePressStyle())
                    .accessibilityLabel(LocalizedStringKey(preset.titleKey))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("accent-preset-" + preset.rawValue)
                }
            }
            .padding(.vertical, 6)
            .opacity(theme.accentFromArtwork ? 0.45 : 1)
            ColorPicker("customization_accent_custom", selection: colorBinding, supportsOpacity: false)
                .accessibilityIdentifier("accent-custom-color")
            Button("customization_accent_reset") {
                theme.accent = EchoAccentColor(hex: EchoAccentColor.defaultHex)
                theme.accentFromArtwork = false
            }
            .disabled(theme.accent.hex == EchoAccentColor.defaultHex && !theme.accentFromArtwork)
        } header: {
            Text("customization_accent_title")
        } footer: {
            Text("customization_accent_detail")
        }
        .accessibilityIdentifier("customization-accent")
    }
}

struct CustomizationHomePreview: View {
    let sections: [HomeSection]
    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(sections.prefix(3))) { section in
                HStack(spacing: 10) {
                    CustomizationIcon(symbol: section.symbol, size: 32)
                    Text(LocalizedStringKey(section.titleKey)).font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.padding(10)
                    .background(EchoDesign.surfaceSunken, in: .rect(cornerRadius: EchoDesign.cornerRadius(12), style: .continuous))
            }
        }.accessibilityHidden(true)
    }
}

private struct CustomizationTabsPreview: View {
    let configuration: TabBarConfiguration
    var body: some View {
        HStack(spacing: 6) {
            ForEach(configuration.tabs) { tab in
                Image(systemName: tab.symbol).font(.subheadline.weight(.medium))
                    .foregroundStyle(tab == configuration.startTab ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity).frame(height: 30)
            }
        }
        .padding(.vertical, 4)
        .background(EchoDesign.surfaceSunken, in: .rect(cornerRadius: EchoDesign.cornerRadius(10), style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A symbol on a small solid square, the same mark Settings uses for its rows.
struct CustomizationIcon: View {
    let symbol: String
    var size: CGFloat = 44
    private let theme = EchoTheme.shared
    var body: some View {
        let fill: Color = theme.style == .hifi ? Color(echoHex: "3A3A3C") : EchoDesign.signal()
        let glyph: Color = theme.style == .hifi ? .white : EchoDesign.onSignal
        Image(systemName: symbol).font(size < 40 ? .subheadline.weight(.semibold) : .title3.weight(.semibold))
            .foregroundStyle(glyph).frame(width: size, height: size)
            .background(fill, in: .rect(cornerRadius: EchoDesign.cornerRadius(size * 0.26), style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    /// The plain card ground of the style in use.
    func customizationSurface(cornerRadius: CGFloat = 20) -> some View {
        echoSurface(cornerRadius)
    }
}
