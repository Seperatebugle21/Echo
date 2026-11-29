import SwiftUI

struct SettingsView: View {
    @Environment(MusicLibraryManager.self) private var library
    @AppStorage(AISettingsStore.enabledKey) private var intelligenceEnabled = false
    @AppStorage("selectedLanguage") private var selectedLanguage = "en"

    @State private var showFirstDeleteAlert = false
    @State private var showFinalDeleteAlert = false
    @State private var showDeleteLyricsAlert = false
    @State private var showClearCacheAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 18) {
                        Image(systemName: "waveform")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeat(.periodic(delay: 2.5)))
                            .frame(width: 68, height: 68)
                            .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 22))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("settingsview_intro_title").font(.title2.bold())
                            Text("settingsview_intro_subtitle").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 12)
                    .echoReveal(0)
                    .listRowBackground(Color.clear)
                }
                personalization
                Section {
                    Toggle(isOn: $intelligenceEnabled) {
                        SettingsRow(title: "ai_title", symbol: "sparkles", color: .orange)
                    }
                    .accessibilityIdentifier("settings-intelligence-enabled")
                    NavigationLink { AISettingsView() } label: {
                        SettingsRow(title: "ai_settings", symbol: "slider.horizontal.3", color: .orange)
                    }
                } header: { Text("settings_experimental") }
                  footer: { Text("settings_intelligence_detail") }
                connections
                Section("settings_section_library") {
                    HStack {
                        SettingsRow(title: "tab_songs", symbol: "music.note", color: .pink)
                        Spacer()
                        Text(library.songs.count, format: .number).foregroundStyle(.secondary).monospacedDigit()
                    }
                    HStack {
                        SettingsRow(title: "tab_playlists", symbol: "music.note.list", color: .purple)
                        Spacer()
                        Text(library.playlists.count, format: .number).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Section("settings_section_about") {
                    HStack {
                        SettingsRow(title: "settings_version", symbol: "info.circle.fill", color: .gray)
                        Spacer()
                        Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                            .foregroundStyle(.secondary)
                    }
                    NavigationLink { DeveloperView() } label: {
                        SettingsRow(title: "settingsview_developer_settings", symbol: "hammer.fill", color: .gray)
                    }
                    Text("settings_made_with").font(.footnote).foregroundStyle(.secondary)
                }
                dangerZone
            }
            .formStyle(.grouped)
            .echoBackground()
            .navigationTitle("tab_settings")
            .navigationBarTitleDisplayMode(.large)
            .alert("alert_cannot_be_undone_title", isPresented: $showFinalDeleteAlert) {
                Button("action_cancel", role: .cancel) {}
                Button("action_delete_everything", role: .destructive) { library.deleteAllSongs() }
            } message: { Text("alert_cannot_be_undone_message") }
            .alert("settingsview_clear_cache_title", isPresented: $showClearCacheAlert) {
                Button("action_cancel", role: .cancel) {}
                Button("settings_clear_cache", role: .destructive) { library.clearCache() }
            } message: { Text("settingsview_clear_cache_message") }
            .alert(
                LocalizedStringKey(
                    "alert_delete_lyrics_title"
                ),
                isPresented:
                    $showDeleteLyricsAlert
            ) {

                Button(
                    LocalizedStringKey(
                        "action_cancel"
                    ),
                    role: .cancel
                ) {}

                Button(
                    LocalizedStringKey(
                        "action_delete"
                    ),
                    role: .destructive
                ) {
                    library.removeAllLyrics()
                }

            } message: {

                Text(
                    LocalizedStringKey(
                        "alert_delete_lyrics_message"
                    )
                )
            }

            .alert(
                LocalizedStringKey(
                    "alert_delete_all_music_title"
                ),
                isPresented:
                    $showFirstDeleteAlert
            ) {

                Button(
                    LocalizedStringKey(
                        "action_cancel"
                    ),
                    role: .cancel
                ) {}

                Button(
                    LocalizedStringKey(
                        "action_continue"
                    ),
                    role: .destructive
                ) {
                    showFinalDeleteAlert = true
                }

            } message: {

                Text(
                    LocalizedStringKey(
                        "alert_delete_all_music_message"
                    )
                )
            }


        }
    }

    private var personalization: some View {
        Section("settingsview_personalization") {
            NavigationLink { AudioOptionsView() } label: {
                SettingsRow(title: "settingsview_audio", symbol: "speaker.wave.2.fill", color: .orange)
            }
            NavigationLink { EqualizerView() } label: {
                SettingsRow(title: "settingsview_equalizer", subtitle: "settingsview_equalizer_detail", symbol: "slider.vertical.3", color: .pink)
            }
            NavigationLink { AppCustomizationSettingsView() } label: {
                SettingsRow(title: "settings_app_customization", subtitle: "home_customization_title", symbol: "paintbrush.pointed.fill", color: .purple)
            }
            Picker(selection: $selectedLanguage) {
                ForEach(EchoLanguage.allCases) { language in
                    Text(verbatim: language.nativeName).tag(language.rawValue)
                }
            } label: {
                SettingsRow(title: "settings_language_label", symbol: "globe", color: .blue)
            }
            .pickerStyle(.menu)
        }
    }

    private var connections: some View {
        Section("settingsview_connections") {
            NavigationLink { EchoLinkView() } label: {
                SettingsRow(title: "echolink_title", subtitle: "echolink_settings_detail", symbol: "laptopcomputer.and.iphone", color: .blue)
            }
            NavigationLink { SettingsLyricsServicesView() } label: {
                SettingsRow(title: "settingsview_lyrics_services", subtitle: "settingsview_lyrics_services_detail", symbol: "text.quote", color: .teal)
            }
            NavigationLink { BackupView() } label: {
                SettingsRow(title: "settings_backup_title", subtitle: "settings_backup_detail", symbol: "externaldrive.fill.badge.timemachine", color: .indigo)
            }
        }
    }

    private var dangerZone: some View {
        Section {
            Button(role: .destructive) { showClearCacheAlert = true } label: {
                SettingsRow(title: "settings_clear_cache", symbol: "arrow.clockwise", color: .red)
            }
            Button(role: .destructive) { showDeleteLyricsAlert = true } label: {
                SettingsRow(title: "settingsview_delete_lyrics", symbol: "text.badge.minus", color: .red)
            }
            Button(role: .destructive) { showFirstDeleteAlert = true } label: {
                SettingsRow(title: "settings_delete_all_music", symbol: "trash.fill", color: .red)
            }
        } header: {
            Label("settings_section_danger", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        } footer: { Text("settingsview_danger_detail") }
    }
}

private struct SettingsRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    let symbol: String
    let color: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.12), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 5)
        }
    }
}

private struct SettingsLyricsServicesView: View {
    @AppStorage("geniusAccessToken") private var geniusToken = ""
    @AppStorage("musixmatchApiKey") private var musixmatchApiKey = ""
    var body: some View {
        Form {
            Section("settingsview_provider_musixmatch") {
                SecureField("settingsview_musixmatch_key", text: $musixmatchApiKey)
            }
            Section {
                SecureField("settingsview_genius_token", text: $geniusToken)
            } header: { Text("settingsview_provider_genius") }
              footer: { Text("settings.genius.footer") }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .echoBackground()
        .navigationTitle("settingsview_lyrics_services")
        .navigationBarTitleDisplayMode(.inline)
    }
}
