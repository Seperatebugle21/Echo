import SwiftUI
import UIKit

/// The first thing Echo shows: what it can do, in seven quick pages. Swipe or tap
/// Continue; the language, look and icon can be picked right away.
struct EchoOnboardingView: View {

    enum Page: Int, CaseIterable, Identifiable {
        case welcome, library, fetch, forYou, yours, together, ready
        var id: Int { rawValue }

        var tint: Color {
            switch self {
            case .welcome: Color(red: 0.88, green: 0.15, blue: 0.23)
            case .library: Color(red: 0.96, green: 0.36, blue: 0.40)
            case .fetch: Color(red: 0.20, green: 0.52, blue: 0.96)
            case .forYou: Color(red: 0.55, green: 0.33, blue: 0.95)
            case .yours: Color(red: 0.98, green: 0.58, blue: 0.16)
            case .together: Color(red: 0.12, green: 0.70, blue: 0.62)
            case .ready: Color(red: 0.88, green: 0.15, blue: 0.23)
            }
        }
        var second: Color {
            switch self {
            case .welcome, .ready: Color(red: 0.42, green: 0.05, blue: 0.24)
            case .library: Color(red: 0.62, green: 0.12, blue: 0.42)
            case .fetch: Color(red: 0.10, green: 0.22, blue: 0.55)
            case .forYou: Color(red: 0.22, green: 0.10, blue: 0.52)
            case .yours: Color(red: 0.80, green: 0.20, blue: 0.28)
            case .together: Color(red: 0.06, green: 0.30, blue: 0.48)
            }
        }
    }

    let onFinished: () -> Void

    @State private var page: Page = .welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            OnboardingBackdrop(tint: page.tint, second: page.second)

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
        }
        // Always the dark look here, whatever the system uses; the rest of Echo keeps its own.
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.selection, trigger: page)
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Page.allCases) { item in
                    Capsule()
                        .fill(item.rawValue <= page.rawValue ? Color.white : Color.white.opacity(0.25))
                        .frame(width: item == page ? 22 : 7, height: 7)
                }
            }
            .animation(.snappy(duration: 0.3), value: page)
            .accessibilityElement()
            .accessibilityLabel(Text("onb2_page \(page.rawValue + 1) \(Page.allCases.count)"))
            Spacer()
            if page != .ready && page != .welcome {
                Button("action_skip") { go(to: .ready) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(.white.opacity(0.14), in: .capsule)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .animation(.snappy(duration: 0.25), value: page)
    }

    private var bottomBar: some View {
        Button(action: next) {
            Text(page == .welcome ? LocalizedStringKey("onb2_start")
                 : page == .ready ? LocalizedStringKey("onb2_listen")
                 : LocalizedStringKey("onboarding_continue"))
                .font(.headline)
                .foregroundStyle(page.second)
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(.white, in: .capsule)
                .contentTransition(.opacity)
                .contentShape(.capsule)
        }
        .buttonStyle(OnboardingPressStyle())
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .animation(.snappy(duration: 0.25), value: page)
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
            OnboardingFeaturePage(active: active, symbol: "music.note.house.fill", tint: item.tint,
                                  title: "onboarding_library_title", subtitle: "onboarding_library_subtitle", features: [
                .init(symbol: "square.and.arrow.down.fill", title: "onb2_import_title", body: "onb2_import_body"),
                .init(symbol: "music.note.list", title: "onboarding_library_feature_playlists_title", body: "onboarding_library_feature_playlists_body"),
                .init(symbol: "text.quote", title: "onb2_widgets_title", body: "onb2_widgets_body"),
            ])
        case .fetch:
            OnboardingFeaturePage(active: active, symbol: "arrow.down.circle.fill", tint: item.tint,
                                  title: "onboarding_fetch_title", subtitle: "onboarding_fetch_subtitle", features: [
                .init(symbol: "magnifyingglass", title: "onboarding_fetch_feature_find_title", body: "onboarding_fetch_feature_find_body"),
                .init(symbol: "link", title: "onb2_links_title", body: "onb2_links_body"),
                .init(symbol: "checkmark.seal.fill", title: "onboarding_fetch_feature_ready_title", body: "onboarding_fetch_feature_ready_body"),
            ])
        case .forYou:
            OnboardingFeaturePage(active: active, symbol: "sparkles", tint: item.tint,
                                  title: "onb2_foryou_title", subtitle: "onb2_foryou_subtitle", features: [
                .init(symbol: "antenna.radiowaves.left.and.right", title: "onb2_stations_title", body: "onb2_stations_body"),
                .init(symbol: "waveform", title: "onb2_flow_title", body: "onb2_flow_body"),
                .init(symbol: "chart.bar.fill", title: "onb2_week_title", body: "onb2_week_body"),
            ])
        case .yours:
            OnboardingYoursPage(active: active)
        case .together:
            OnboardingFeaturePage(active: active, symbol: "laptopcomputer.and.iphone", tint: item.tint,
                                  title: "onb2_together_title", subtitle: "onb2_together_subtitle", features: [
                .init(symbol: "desktopcomputer", title: "echolink_title", body: "onb2_link_body"),
                .init(symbol: "person.2.fill", title: "online_title", body: "onb2_online_body"),
                .init(symbol: "applewatch", title: "watch_title", body: "onb2_watch_body"),
            ])
        case .ready:
            OnboardingReadyPage(active: active)
        }
    }
}

// MARK: - Background

/// Slowly moving color behind every page; it takes the page's colors when you swipe.
private struct OnboardingBackdrop: View {
    let tint: Color
    let second: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let a = Float(sin(t * 0.35) * 0.12), b = Float(cos(t * 0.27) * 0.12)
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.5 + a, 0.45 + b], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ], colors: [
                tint, second, tint.opacity(0.8),
                second, tint.opacity(0.9), .black,
                .black, second.opacity(0.9), .black,
            ])
        }
        .overlay(Color.black.opacity(0.18))
        .animation(.smooth(duration: 0.6), value: tint)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Pieces

private struct OnboardingPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// Fades and lifts a page's parts in one after another when the page becomes the active one.
private struct OnboardingEntrance: ViewModifier {
    let active: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // Still faintly there while a swipe brings the page in, then it lifts into place.
            .opacity(active ? 1 : 0.3)
            .offset(y: active || reduceMotion ? 0 : 14)
            .animation(reduceMotion ? .easeOut(duration: 0.2)
                       : .snappy(duration: 0.42).delay(active ? 0.05 + Double(order) * 0.06 : 0), value: active)
    }
}

private extension View {
    func entrance(_ active: Bool, _ order: Int) -> some View { modifier(OnboardingEntrance(active: active, order: order)) }
}

/// A big symbol on frosted glass with a soft glow, bouncing in when its page appears.
private struct OnboardingHero: View {
    let symbol: String
    let tint: Color
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.55)).frame(width: 150, height: 150).blur(radius: 40)
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(.ultraThinMaterial)
                .frame(width: 112, height: 112)
                .overlay {
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            Image(systemName: symbol)
                .font(.system(size: 48, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.bounce, options: .speed(1.4), value: active)
        }
        .scaleEffect(active || reduceMotion ? 1 : 0.85)
        .rotationEffect(.degrees(active || reduceMotion ? 0 : -6))
        .animation(.spring(duration: 0.5, bounce: 0.35), value: active)
        .accessibilityHidden(true)
    }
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
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.9), in: .rect(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(feature.title).font(.headline)
                Text(feature.body).font(.subheadline).foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.white.opacity(0.09), in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.1)) }
        .accessibilityElement(children: .combine)
    }
}

private struct OnboardingTitle: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let active: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .multilineTextAlignment(.center)
                .entrance(active, 1)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .entrance(active, 2)
        }
        .padding(.horizontal, 8)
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
            VStack(spacing: 26) {
                OnboardingHero(symbol: symbol, tint: tint, active: active)
                    .padding(.top, 18)
                OnboardingTitle(title: title, subtitle: subtitle, active: active)
                VStack(spacing: 10) {
                    ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                        OnboardingFeatureRow(feature: feature, tint: tint)
                            .entrance(active, 3 + index)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .foregroundStyle(.white)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct OnboardingWelcomePage: View {
    let active: Bool
    @AppStorage("selectedLanguage") private var selectedLanguage = "en"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let orbit = ["music.note", "headphones", "waveform", "heart.fill", "music.mic", "radio.fill"]

    var body: some View {
        VStack(spacing: 30) {
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(Color.white.opacity(0.18)).frame(width: 230, height: 230).blur(radius: 50)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !active)) { context in
                    let angle = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * 0.35
                    ZStack {
                        ForEach(Array(orbit.enumerated()), id: \.offset) { index, symbol in
                            let a = angle + Double(index) / Double(orbit.count) * 2 * .pi
                            Image(systemName: symbol)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.14), in: .circle)
                                .offset(x: cos(a) * 118, y: sin(a) * 118 * 0.55)
                                .scaleEffect(0.8 + 0.25 * (sin(a) + 1) / 2)
                                .zIndex(sin(a))
                        }
                    }
                }
                Image(EchoAppIcon.current.previewName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 120, height: 120)
                    .clipShape(.rect(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .scaleEffect(active || reduceMotion ? 1 : 0.7)
                    .animation(.spring(duration: 0.6, bounce: 0.4), value: active)
            }
            .frame(height: 250)
            .accessibilityHidden(true)

            OnboardingTitle(title: "onboarding_welcome_title", subtitle: "onboarding_welcome_subtitle", active: active)
                .padding(.horizontal, 24)

            Menu {
                Picker(selection: $selectedLanguage) {
                    ForEach(EchoLanguage.allCases) { language in
                        Text(verbatim: language.nativeName).tag(language.rawValue)
                    }
                } label: { EmptyView() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "globe")
                    Text(verbatim: (EchoLanguage(identifier: selectedLanguage) ?? .en).nativeName)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(.white.opacity(0.14), in: .capsule)
            }
            .accessibilityLabel(Text("settings_language_section"))
            .entrance(active, 3)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }
}

private struct OnboardingYoursPage: View {
    let active: Bool
    @State private var theme = EchoTheme.shared
    @State private var icon: EchoAppIcon = .classic

    private let modes: [(String, LocalizedStringKey, String)] = [
        ("system", "appearance_system", "circle.lefthalf.filled"),
        ("light", "appearance_light", "sun.max.fill"),
        ("dark", "appearance_dark", "moon.fill"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                OnboardingHero(symbol: "paintpalette.fill", tint: EchoOnboardingView.Page.yours.tint, active: active)
                    .padding(.top, 18)
                OnboardingTitle(title: "onb2_yours_title", subtitle: "onb2_yours_subtitle", active: active)

                VStack(alignment: .leading, spacing: 12) {
                    Text("settings_appearance_title").font(.headline)
                    HStack(spacing: 10) {
                        ForEach(modes, id: \.0) { mode in
                            let selected = theme.mode == mode.0 || (mode.0 == "system" && !["light", "dark", "custom"].contains(theme.mode))
                            Button {
                                withAnimation(.snappy(duration: 0.25)) { theme.mode = mode.0 }
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: mode.2).font(.title3)
                                    Text(mode.1).font(.footnote.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 74)
                                .background(selected ? Color.white.opacity(0.28) : Color.white.opacity(0.08),
                                            in: .rect(cornerRadius: 16, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(.white.opacity(selected ? 0.8 : 0.1), lineWidth: selected ? 2 : 1)
                                }
                            }
                            .buttonStyle(OnboardingPressStyle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .entrance(active, 3)

                VStack(alignment: .leading, spacing: 12) {
                    Text("app_icon_title").font(.headline).padding(.horizontal, 24)
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(EchoAppIcon.allCases) { item in
                                Button { choose(item) } label: {
                                    Image(item.previewName)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 64, height: 64)
                                        .clipShape(.rect(cornerRadius: 15, style: .continuous))
                                        .padding(3)
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .strokeBorder(.white, lineWidth: item == icon ? 2.5 : 0)
                                        }
                                        .scaleEffect(item == icon ? 1.06 : 1)
                                }
                                .buttonStyle(OnboardingPressStyle())
                                .accessibilityLabel(Text(item.titleKey))
                                .accessibilityAddTraits(item == icon ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .scrollIndicators(.hidden)
                    .contentMargins(.horizontal, 24, for: .scrollContent)
                }
                .padding(.horizontal, -24)
                .entrance(active, 4)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .foregroundStyle(.white)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { icon = EchoAppIcon.current }
        .sensoryFeedback(.selection, trigger: icon)
    }

    private func choose(_ item: EchoAppIcon) {
        guard item != icon, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = icon
        withAnimation(.snappy(duration: 0.25)) { icon = item }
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

    private let lines: [(String, LocalizedStringKey)] = [
        ("music.note.house.fill", "onboarding_ready_library"),
        ("sparkles", "onboarding_ready_learning"),
        ("arrow.down.circle.fill", "onboarding_ready_fetch"),
    ]

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(.white.opacity(0.18)).frame(width: 170, height: 170).blur(radius: 40)
                Circle()
                    .trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 116, height: 116)
                Image(systemName: "checkmark")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(drawn ? 1 : 0.3)
                    .opacity(drawn ? 1 : 0)
            }
            .accessibilityHidden(true)

            OnboardingTitle(title: "onboarding_ready_title", subtitle: "onboarding_ready_subtitle", active: active)
                .padding(.horizontal, 24)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    Label { Text(line.1) } icon: { Image(systemName: line.0) }
                        .font(.body.weight(.medium))
                        .entrance(active, 3 + index)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.09), in: .rect(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 24)

            Text("onboarding_ready_footer")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .entrance(active, 6)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .onChange(of: active, initial: true) {
            if active {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.55).delay(0.1)) { drawn = true }
            } else {
                drawn = false
            }
        }
    }
}
