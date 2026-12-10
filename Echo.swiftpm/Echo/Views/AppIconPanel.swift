import SwiftUI
import UIKit

/// Echo's Home Screen icons. The classic icon is the primary one; the others are
/// alternate icons from the asset catalog (AppIcon-<Name>, made by Scripts/make-app-icons.py).
enum EchoAppIcon: String, CaseIterable, Identifiable {
    case classic, waves, forward, ripple, fade, cassette, play, headphones, valley, vinyl, notes, pulse, letter

    var id: String { rawValue }
    var alternateName: String? {
        self == .classic ? nil : "AppIcon-" + rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }
    var previewName: String { "AppIconPreview-" + rawValue }
    var titleKey: LocalizedStringKey { LocalizedStringKey("app_icon_" + rawValue) }

    @MainActor static var current: EchoAppIcon {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .classic
    }
}

/// Settings → App customization → App icon.
struct AppIconPanel: View {
    @State private var selected: EchoAppIcon = .classic
    @State private var changing = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                CustomizationIcon(symbol: "app.badge.fill")
                VStack(alignment: .leading, spacing: 4) {
                    Text("app_icon_title").font(.headline)
                    Text(selected.titleKey).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if changing { ProgressView() }
            }
            Text("app_icon_detail").font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72, maximum: 96), spacing: 14)], spacing: 16) {
                ForEach(EchoAppIcon.allCases) { icon in
                    let isSelected = icon == selected
                    Button { choose(icon) } label: {
                        VStack(spacing: 6) {
                            Image(icon.previewName)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 64)
                                .clipShape(.rect(cornerRadius: 15, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
                                }
                                .padding(3)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5)
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title3)
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.accentColor)
                                            .offset(x: 4, y: 4)
                                    }
                                }
                            Text(icon.titleKey)
                                .font(.caption2.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HomePressStyle())
                    .disabled(changing)
                    .accessibilityLabel(icon.titleKey)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("app-icon-" + icon.rawValue)
                }
            }
            if failed {
                Label("app_icon_failed", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
        }
        .padding(18)
        .customizationSurface()
        .accessibilityIdentifier("customization-app-icon")
        .onAppear { selected = EchoAppIcon.current }
    }

    private func choose(_ icon: EchoAppIcon) {
        guard icon != selected, UIApplication.shared.supportsAlternateIcons else {
            if !UIApplication.shared.supportsAlternateIcons { failed = true }
            return
        }
        changing = true
        failed = false
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
                withAnimation(.snappy) { selected = icon }
            } catch {
                failed = true
            }
            changing = false
        }
    }
}
