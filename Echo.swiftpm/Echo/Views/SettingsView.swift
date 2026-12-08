import SwiftUI

struct SettingsView: View {
    @Environment(MusicLibraryManager.self) private var library
    @AppStorage(AISettingsStore.enabledKey) private var intelligenceEnabled = false
    @AppStorage("selectedLanguage") private var selectedLanguage = "en"

    @State private var showFirstDeleteAlert = false
    @State private var showFinalDeleteAlert = false
    @State private var showDeleteLyricsAlert = false
    @State private var showClearCacheAlert = false
    @State private var showBridge = false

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
                    NavigationLink { BridgeLicensesView() } label: {
                        SettingsRow(title: "bridge_licenses_title", symbol: "doc.text.fill", color: .gray)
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
            Button { showBridge = true } label: {
                HStack {
                    SettingsRow(title: "bridge_title", subtitle: "bridge_settings_detail", symbol: "arrow.up.forward.app.fill", color: .red)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .fullScreenCover(isPresented: $showBridge) { BridgeView().environment(library) }
            NavigationLink { WatchSettingsView() } label: {
                SettingsRow(title: "watch_title", subtitle: "watch_settings_detail", symbol: "applewatch", color: .pink)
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
    @AppStorage(MusixmatchUserToken.tokenKey) private var musixmatchToken = ""
    @AppStorage(MusixmatchUserToken.generatedTokenKey) private var generatedToken = ""
    @State private var tokenInput = ""
    @State private var generating = false
    @State private var generateFailed = false

    private var deviceAppID: String {
        UIDevice.current.userInterfaceIdiom == .pad ? MusixmatchUserToken.padAppID : MusixmatchUserToken.phoneAppID
    }
    private var inputIsInvalid: Bool {
        let text = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && MusixmatchUserToken.extract(text) == nil
    }

    var body: some View {
        Form {
            Section {
                TextField("settingsview_musixmatch_token_placeholder", text: $tokenInput, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .lineLimit(1...3)
                    .onChange(of: tokenInput) { _, value in useTypedToken(value) }
                if inputIsInvalid {
                    Label("settingsview_musixmatch_invalid", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.red)
                } else if !musixmatchToken.isEmpty {
                    Label(musixmatchToken == generatedToken ? "settingsview_musixmatch_generated" : "settingsview_musixmatch_own",
                          systemImage: "checkmark.seal.fill")
                        .font(.footnote).foregroundStyle(.green)
                }
                Button {
                    Task { await generate() }
                } label: {
                    HStack {
                        Label(generating ? "settingsview_musixmatch_generating" : "settingsview_musixmatch_generate",
                              systemImage: "wand.and.stars")
                        Spacer()
                        if generating { ProgressView() }
                    }
                }
                .disabled(generating)
                if generateFailed {
                    Text("settingsview_musixmatch_generate_failed").font(.footnote).foregroundStyle(.secondary)
                }
                if !musixmatchToken.isEmpty {
                    Button("settingsview_musixmatch_remove", role: .destructive) {
                        tokenInput = ""
                        musixmatchToken = ""
                    }
                }
            } header: { Text("settingsview_musixmatch_token") }
              footer: { Text("settingsview_musixmatch_footer") }
            Section("settingsview_provider_musixmatch") {
                SecureField("settingsview_musixmatch_key", text: $musixmatchApiKey)
            }
            Section {
                SecureField("settingsview_genius_token", text: $geniusToken)
            } header: { Text("settingsview_provider_genius") }
              footer: { Text("settings.genius.footer") }
        }
        .onAppear { if tokenInput.isEmpty { tokenInput = musixmatchToken } }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .echoBackground()
        .navigationTitle("settingsview_lyrics_services")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Accepts a bare token or pasted debug info; the field then shows just the token.
    private func useTypedToken(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != musixmatchToken else { return }
        if text.isEmpty { musixmatchToken = ""; return }
        guard let token = MusixmatchUserToken.extract(text) else { return }
        generateFailed = false
        MusixmatchUserToken.save(token, appID: deviceAppID, generated: false)
        musixmatchToken = token
        if token != value { tokenInput = token }
    }

    private func generate() async {
        generating = true
        generateFailed = false
        defer { generating = false }
        let appID = deviceAppID
        do {
            let token = try await MusixmatchUserToken.requestAnonymous(appID: appID)
            MusixmatchUserToken.save(token, appID: appID, generated: true)
            generatedToken = token
            musixmatchToken = token
            tokenInput = token
        } catch {
            generateFailed = true
        }
    }
}
