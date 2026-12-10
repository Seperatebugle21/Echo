import SwiftUI

/// Settings for the on-device taste model behind autoplay, Flow and the
/// recommendations on Home and in Fetch.
struct TasteSettingsView: View {
    @State private var taste = EchoTaste.shared
    @State private var confirmReset = false
    @State private var confirmUnhide = false

    var body: some View {
        List {
            Section {
                Toggle(isOn: $taste.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("taste_learning_toggle")
                        Text("taste_learning_detail")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("taste_privacy_footer")
            }

            Section {
                explanation("forward.end.fill", "taste_explain_skip")
                explanation("checkmark.circle.fill", "taste_explain_complete")
                explanation("clock.arrow.circlepath", "taste_explain_decay")
                explanation("hand.thumbsdown.fill", "taste_explain_hide")
            } header: {
                Text("taste_how_title")
            }

            Section {
                Button("taste_unhide_all") { confirmUnhide = true }
                    .disabled(taste.hiddenCount == 0)
                Button("taste_reset", role: .destructive) { confirmReset = true }
                    .disabled(!taste.hasSignals)
            } footer: {
                Text("taste_reset_footer")
            }
        }
        .navigationTitle("taste_settings_title")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("taste_reset_confirm", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("taste_reset", role: .destructive) { taste.reset() }
        }
        .confirmationDialog("taste_unhide_confirm", isPresented: $confirmUnhide, titleVisibility: .visible) {
            Button("taste_unhide_all") { taste.unhideAll() }
        }
    }

    private func explanation(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text).font(.subheadline)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
    }
}
