import SwiftUI
import UIKit

/// The first thing Echo shows: what it can do, in seven short pages. Swipe or tap
/// Continue; the language, light or dark, the style and the icon can be picked right away.
/// Plain ground, type and symbols: it follows light and dark and the chosen style.
struct EchoOnboardingView: View {

    enum Page: Int, CaseIterable, Identifiable {
        case welcome, library, fetch, forYou, yours, together, ready
        var id: Int { rawValue }

        /// Each page borrows the ink of the part of Echo it introduces.
        var tab: AppTab {
            switch self {
            case .welcome, .ready: .home
            case .library: .library
            case .fetch: .fetch
            case .forYou: .search
            case .yours: .favorites
            case .together: .social
            }
        }
        @MainActor var tint: Color { EchoDesign.ink(for: tab, forText: true) }
    }

    let onFinished: () -> Void

    @State private var page: Page = .welcome
    @State private var theme = EchoTheme.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = theme.style
        VStack(spacing: 0) {
            topBar
            TabView(selection: $page) {
                ForEach(Page.allCases) { item in
                    content(for: item, active: item == page)
                        .tag(item)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            bottomBar
        }
        .background(EchoDesign.ground.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: page)
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(Page.allCases) { item in
                    Capsule()
                        .fill(item.rawValue <= page.rawValue ? Color.primary : Color.primary.opacity(0.16))
                        .frame(width: item == page ? 20 : 6, height: 6)
                }
            }
            .animation(reduceMotion ? nil : EchoMotion.snappy, value: page)
            .accessibilityElement()
            .accessibilityLabel(Text("onb2_page \(page.rawValue + 1) \(Page.allCases.count)"))
            Spacer()
            if page != .ready && page != .welcome {
                Button("action_skip") { go(to: .ready) }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .transition(.opacity)
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .animation(reduceMotion ? nil : EchoMotion.snappy, value: page)
    }

    private var bottomBar: some View {
        Button(action: next) {
            Text(page == .welcome ? LocalizedStringKey("onb2_start")
                 : page == .ready ? LocalizedStringKey("onb2_listen")
                 : LocalizedStringKey("onboarding_continue"))
                .contentTransition(.opacity)
                .frame(minHeight: 52)
        }
        .buttonStyle(EchoPrimaryButtonStyle())
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .animation(reduceMotion ? nil : EchoMotion.snappy, value: page)
        .accessibilityIdentifier("onboarding-next")
    }

    private func next() {
        guard let following = Page(rawValue: page.rawValue + 1) else {
            onFinished()
            return
        }
        go(to: following)
    }

    private func go(to target: Page) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.38)) { page = target }
    }

    // MARK: - Pages

    @ViewBuilder
    private func content(for item: Page, active: Bool) -> some View {
        switch item {
        case .welcome:
            OnboardingWelcomePage(active: active)
        case .library:
            OnboardingFeaturePage(active: active, symbol: "music.note.house", tint: item.tint,
                                  title: "onboarding_library_title", subtitle: "onboarding_library_subtitle", features: [
                .init(symbol: "square.and.arrow.down", title: "onb2_import_title", body: "onb2_import_body"),
                .init(symbol: "music.note.list", title: "onboarding_library_feature_playlists_title", body: "onboarding_library_feature_playlists_body"),
                .init(symbol: "quote.bubble", title: "onb2_widgets_title", body: "onb2_widgets_body"),
            ])
        case .fetch:
            OnboardingFeaturePage(active: active, symbol: "arrow.down.circle", tint: item.tint,
                                  title: "onboarding_fetch_title", subtitle: "onboarding_fetch_subtitle", features: [
                .init(symbol: "magnifyingglass", title: "onboarding_fetch_feature_find_title", body: "onboarding_fetch_feature_find_body"),
                .init(symbol: "link", title: "onb2_links_title", body: "onb2_links_body"),
                .init(symbol: "checkmark.seal", title: "onboarding_fetch_feature_ready_title", body: "onboarding_fetch_feature_ready_body"),
            ])
        case .forYou:
            OnboardingFeaturePage(active: active, symbol: "dot.radiowaves.left.and.right", tint: item.tint,
                                  title: "onb2_foryou_title", subtitle: "onb2_foryou_subtitle", features: [
                .init(symbol: "antenna.radiowaves.left.and.right", title: "onb2_stations_title", body: "onb2_stations_body"),
                .init(symbol: "waveform", title: "onb2_flow_title", body: "onb2_flow_body"),
                .init(symbol: "chart.bar", title: "onb2_week_title", body: "onb2_week_body"),
            ])
        case .yours:
            OnboardingYoursPage(active: active)
        case .together:
            OnboardingFeaturePage(active: active, symbol: "laptopcomputer.and.iphone", tint: item.tint,
                                  title: "onb2_together_title", subtitle: "onb2_together_subtitle", features: [
                .init(symbol: "desktopcomputer", title: "echolink_title", body: "onb2_link_body"),
                .init(symbol: "person.2", title: "online_title", body: "onb2_online_body"),
                .init(symbol: "applewatch", title: "watch_title", body: "onb2_watch_body"),
            ])
        case .ready:
            OnboardingReadyPage(active: active)
        }
    }
}

// MARK: - Pieces

/// Lifts a page's parts in one after another when the page becomes the active one.
private struct OnboardingEntrance: ViewModifier {
    let active: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // Still faintly there while a swipe brings the page in, then it settles into place.
            .opacity(active ? 1 : 0.25)
            .offset(y: active || reduceMotion ? 0 : 10)
            .animation(reduceMotion ? .easeOut(duration: 0.2)
                       : .snappy(duration: 0.4).delay(active ? 0.04 + Double(order) * 0.05 : 0), value: active)
    }
}

private extension View {
    func entrance(_ active: Bool, _ order: Int) -> some View { modifier(OnboardingEntrance(active: active, order: order)) }
}

struct OnboardingFeature: Identifiable {
    let symbol: String
    let title: LocalizedStringKey
    let body: LocalizedStringKey
    var id: String { symbol }
}

private struct OnboardingFeatureRow: View {
    let feature: OnboardingFeature
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Image(systemName: feature.symbol)
                .font(.title3.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title).font(.headline)
                Text(feature.body).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The page's own symbol, title and one line under it, set flush left like a page heading.
private struct OnboardingHeading: View {
    let symbol: String?
    let tint: Color
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(tint)
                    .symbolEffect(.bounce, options: .nonRepeating, value: active)
                    .padding(.bottom, 10)
                    .accessibilityHidden(true)
                    .entrance(active, 0)
            }
            Text(title)
                .font(EchoDesign.displayFont(.largeTitle))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .entrance(active, 1)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .entrance(active, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Page layouts

private struct OnboardingFeaturePage: View {
    let active: Bool
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let features: [OnboardingFeature]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                OnboardingHeading(symbol: symbol, tint: tint, title: title, subtitle: subtitle, active: active)
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                        OnboardingFeatureRow(feature: feature, tint: tint)
                            .entrance(active, 3 + index)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct OnboardingWelcomePage: View {
    let active: Bool
    @AppStorage("selectedLanguage") private var selectedLanguage = "en"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image(EchoAppIcon.current.previewName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(.rect(cornerRadius: 22, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                    .scaleEffect(active || reduceMotion ? 1 : 0.9)
                    .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.25), value: active)
                    .padding(.bottom, 34)
                    .accessibilityHidden(true)

                OnboardingHeading(symbol: nil, tint: .primary,
                                  title: "onboarding_welcome_title", subtitle: "onboarding_welcome_subtitle", active: active)
                    .padding(.bottom, 40)

                Menu {
                    Picker(selection: $selectedLanguage) {
                        ForEach(EchoLanguage.allCases) { language in
                            Text(verbatim: language.nativeName).tag(language.rawValue)
                        }
                    } label: { EmptyView() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "globe")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("settings_language_section")
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Text(verbatim: (EchoLanguage(identifier: selectedLanguage) ?? .en).nativeName)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .font(.body)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .echoSurface(14)
                    .contentShape(.rect)
                }
                .tint(.primary)
                .accessibilityLabel(Text("settings_language_section"))
                .entrance(active, 3)
            }
            .padding(.horizontal, 28)
            .padding(.top, 56)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct OnboardingYoursPage: View {
    let active: Bool
    @Bindable private var theme = EchoTheme.shared
    @State private var icon: EchoAppIcon = .classic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                OnboardingHeading(symbol: "paintbrush.pointed", tint: EchoOnboardingView.Page.yours.tint,
                                  title: "onb2_yours_title", subtitle: "onb2_yours_subtitle", active: active)

                VStack(alignment: .leading, spacing: 12) {
                    Text("style_header").font(.headline)
                    EchoStylePicker(selection: $theme.style)
                }
                .entrance(active, 3)

                VStack(alignment: .leading, spacing: 12) {
                    Text("settings_appearance_title").font(.headline)
                    Picker("settings_appearance_title", selection: $theme.mode) {
                        Text("appearance_system").tag("system")
                        Text("appearance_light").tag("light")
                        Text("appearance_dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .entrance(active, 4)

                VStack(alignment: .leading, spacing: 12) {
                    Text("app_icon_title").font(.headline).padding(.horizontal, 28)
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(EchoAppIcon.allCases) { item in
                                Button { choose(item) } label: {
                                    Image(item.previewName)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 60, height: 60)
                                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                                        .padding(3)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                                .strokeBorder(Color.primary, lineWidth: item == icon ? 2 : 0)
                                        }
                                }
                                .buttonStyle(HomePressStyle())
                                .accessibilityLabel(Text(item.titleKey))
                                .accessibilityAddTraits(item == icon ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)
                    .contentMargins(.horizontal, 28, for: .scrollContent)
                }
                .padding(.horizontal, -28)
                .entrance(active, 5)
            }
            .padding(.horizontal, 28)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { icon = EchoAppIcon.current }
        .sensoryFeedback(.selection, trigger: icon)
    }

    private func choose(_ item: EchoAppIcon) {
        guard item != icon, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = icon
        withAnimation(reduceMotion ? nil : EchoMotion.snappy) { icon = item }
        Task {
            do { try await UIApplication.shared.setAlternateIconName(item.alternateName) }
            catch { withAnimation { icon = previous } }
        }
    }
}

private struct OnboardingReadyPage: View {
    let active: Bool
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let lines: [(String, LocalizedStringKey, AppTab)] = [
        ("music.note.house", "onboarding_ready_library", .library),
        ("dot.radiowaves.left.and.right", "onboarding_ready_learning", .search),
        ("arrow.down.circle", "onboarding_ready_fetch", .fetch),
    ]

    var body: some View {
        let tint = EchoOnboardingView.Page.ready.tint
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                VStack(alignment: .leading, spacing: 12) {
                    ZStack {
                        Circle()
                            .trim(from: 0, to: drawn ? 1 : 0)
                            .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "checkmark")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(tint)
                            .scaleEffect(drawn ? 1 : 0.4)
                            .opacity(drawn ? 1 : 0)
                    }
                    .frame(width: 60, height: 60)
                    .padding(.bottom, 10)
                    .accessibilityHidden(true)

                    OnboardingHeading(symbol: nil, tint: tint,
                                      title: "onboarding_ready_title", subtitle: "onboarding_ready_subtitle", active: active)
                }

                VStack(alignment: .leading, spacing: 22) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        HStack(spacing: 16) {
                            Image(systemName: line.0)
                                .font(.title3.weight(.medium))
                                .foregroundStyle(EchoDesign.ink(for: line.2, forText: true))
                                .frame(width: 30)
                                .accessibilityHidden(true)
                            Text(line.1).font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .entrance(active, 3 + index)
                    }
                }

                Text("onboarding_ready_footer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .entrance(active, 6)
            }
            .padding(.horizontal, 28)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: active, initial: true) {
            if active {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.55).delay(0.1)) { drawn = true }
            } else {
                drawn = false
            }
        }
    }
}
