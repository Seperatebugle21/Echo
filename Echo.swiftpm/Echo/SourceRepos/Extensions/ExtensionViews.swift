import SwiftUI
import AVFoundation

// MARK: - Registry

/// The extensions a registry lists: what each would do in Echo, install, update.
struct RegistryView: View {
    let repositoryURL: URL
    @State private var store = SourceRepositoryStore.shared
    @State private var message: String?

    private var repository: SourceRepository? { store.repositories.first { $0.url == repositoryURL } }

    var body: some View {
        List {
            if let repository {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: repository.manifest.name).font(.headline)
                        Text(verbatim: repository.url.absoluteString)
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Text(String(format: String(localized: "extensions_registry_updated"),
                                    repository.updated.formatted(date: .abbreviated, time: .shortened)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let message {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("extensions_registry_footer")
                }

                Section("extensions_available") {
                    ForEach(repository.extensions ?? []) { listing in
                        NavigationLink {
                            ExtensionListingView(repositoryURL: repositoryURL, listingID: listing.id)
                        } label: {
                            ExtensionListingRow(listing: listing, repository: repository)
                        }
                    }
                }
            } else {
                ContentUnavailableView("extensions_registry_gone", systemImage: "shippingbox")
            }
        }
        .echoBackground()
        .navigationTitle(repository?.manifest.name ?? "")
        .refreshable { await refresh() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await refresh() }
                } label: {
                    Label("sources_refresh", systemImage: "arrow.clockwise")
                }
                .disabled(store.refreshing.contains(repositoryURL.absoluteString))
            }
        }
        // Reads each package's manifest once per version, to show what works.
        .task {
            if let repository { await store.checkAll(in: repository) }
        }
    }

    private func refresh() async {
        guard let repository else { return }
        message = nil
        do {
            try await store.refresh(repository)
            if let updated = self.repository { await store.checkAll(in: updated) }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct ExtensionListingRow: View {
    let listing: RegistryExtension
    let repository: SourceRepository
    @State private var store = SourceRepositoryStore.shared

    var body: some View {
        HStack(spacing: 12) {
            ExtensionIcon(url: listing.iconURL, localID: nil)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: listing.name).font(.headline).lineLimit(1)
                    Text(verbatim: listing.version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if let summary = listing.summary {
                    Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                status
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if let installed = store.installedExtension(listing.id) {
            if ExtensionVersion.isNewer(listing.version, than: installed.version) {
                ExtensionTag(text: String(localized: "extensions_update_available"), tint: .blue)
            } else {
                ExtensionTag(text: String(localized: "extensions_status_installed"), tint: .green)
            }
        } else if store.busy.contains(listing.id) {
            ProgressView().controlSize(.small)
        } else if let check = store.check(for: listing, in: repository) {
            if let compatibility = check.compatibility {
                ExtensionStatusTag(status: compatibility.status)
            } else {
                ExtensionTag(text: String(localized: "extensions_status_unreadable"), tint: .red)
            }
        } else {
            ExtensionTag(text: String(localized: "extensions_status_unchecked"), tint: .gray)
        }
    }
}

/// One registry entry: details, compatibility and the install button.
struct ExtensionListingView: View {
    let repositoryURL: URL
    let listingID: String
    @State private var store = SourceRepositoryStore.shared
    @State private var message: String?

    private var repository: SourceRepository? { store.repositories.first { $0.url == repositoryURL } }
    private var listing: RegistryExtension? { repository?.extensions?.first { $0.id == listingID } }

    var body: some View {
        List {
            if let repository, let listing {
                Section {
                    HStack(spacing: 14) {
                        ExtensionIcon(url: listing.iconURL, localID: nil, size: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: listing.name).font(.title3.weight(.semibold))
                            Text(verbatim: "\(listing.id) · \(listing.version)")
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                            if let author = listing.author ?? store.check(for: listing, in: repository)?.author {
                                Text(verbatim: author).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let summary = listing.summary {
                        Text(verbatim: summary).font(.subheadline)
                    }
                    if !listing.tags.isEmpty {
                        Text(verbatim: listing.tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }

                compatibilitySection(listing, repository)

                Section {
                    actionButton(listing, repository)
                    if let message {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                } footer: {
                    if let checksum = listing.sha256 {
                        Text(String(format: String(localized: "extensions_checksum_footer"), String(checksum.prefix(16))))
                    } else {
                        Text("extensions_no_checksum_footer")
                    }
                }

                if let check = store.check(for: listing, in: repository), !check.hosts.isEmpty {
                    Section("extensions_network") {
                        Text(verbatim: check.hosts.joined(separator: "\n"))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .echoBackground()
        .navigationTitle(listing?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let repository, let listing, store.check(for: listing, in: repository) == nil {
                await store.check(listing, in: repository)
            }
        }
    }

    @ViewBuilder
    private func compatibilitySection(_ listing: RegistryExtension, _ repository: SourceRepository) -> some View {
        Section("extensions_compatibility") {
            if store.busy.contains(listing.id) {
                HStack(spacing: 10) { ProgressView(); Text("extensions_checking").foregroundStyle(.secondary) }
            } else if let check = store.check(for: listing, in: repository) {
                if let compatibility = check.compatibility {
                    ExtensionCompatibilityView(compatibility: compatibility)
                } else if let error = check.error {
                    Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
            Button {
                Task { await store.check(listing, in: repository) }
            } label: {
                Label("extensions_check_again", systemImage: "checkmark.shield")
            }
            .disabled(store.busy.contains(listing.id))
        }
    }

    @ViewBuilder
    private func actionButton(_ listing: RegistryExtension, _ repository: SourceRepository) -> some View {
        let installed = store.installedExtension(listing.id)
        let compatible = store.check(for: listing, in: repository)?.compatibility.map { $0.status != .incompatible }
        if let installed, !ExtensionVersion.isNewer(listing.version, than: installed.version) {
            NavigationLink {
                ExtensionDetailView(extensionID: installed.id)
            } label: {
                Label("extensions_open_installed", systemImage: "checkmark.circle.fill")
            }
        } else {
            Button {
                Task {
                    message = nil
                    do { try await store.install(listing, from: repository) } catch { message = error.localizedDescription }
                }
            } label: {
                Label(LocalizedStringKey(installed == nil ? "extensions_install" : "extensions_update"),
                      systemImage: installed == nil ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
            }
            .disabled(store.busy.contains(listing.id) || compatible == false)
            if compatible == false {
                Text("extensions_cannot_install").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Installed extension

struct InstalledExtensionRow: View {
    let item: InstalledExtension
    @State private var store = SourceRepositoryStore.shared

    var body: some View {
        HStack(spacing: 12) {
            ExtensionIcon(url: item.listing.iconURL, localID: item.id)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: item.name).font(.headline).lineLimit(1)
                    Text(verbatim: item.version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    ForEach(item.compatibility.capabilities, id: \.self) { SourceCapabilityBadge(capability: $0) }
                }
                if let update = store.availableUpdate(for: item) {
                    ExtensionTag(text: String(format: String(localized: "extensions_update_to"), update.0.version), tint: .blue)
                } else if !ExtensionSettings.missing(for: item).isEmpty {
                    ExtensionTag(text: String(localized: "extensions_needs_setup"), tint: .orange)
                }
            }
        }
    }
}

/// An installed extension: what it can do, its settings, updates, log.
struct ExtensionDetailView: View {
    let extensionID: String
    @State private var store = SourceRepositoryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var edited = false
    @State private var message: String?
    @State private var actionRunning: String?
    @State private var log: [ExtensionRuntime.LogLine] = []
    @State private var confirmRemove = false
    @State private var quality = ""

    private var item: InstalledExtension? { store.installedExtension(extensionID) }

    var body: some View {
        List {
            if let item {
                header(item)
                Section("extensions_compatibility") {
                    ExtensionCompatibilityView(compatibility: item.compatibility,
                                               download: ExtensionDownloadPolicy.current(item.compatibility.download, for: item))
                    let missing = ExtensionSettings.missing(for: item)
                    if !missing.isEmpty, !edited {
                        Label(String(format: String(localized: "extensions_note_needs_settings"), missing.joined(separator: ", ")),
                              systemImage: "gearshape.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                }
                if !item.compatibility.capabilities.isEmpty {
                    Section {
                        Toggle("extensions_enabled", isOn: Binding(
                            get: { store.isEnabled(store.entry(for: item)) },
                            set: { store.setEnabled($0, for: store.entry(for: item)) }))
                        if item.compatibility.features.contains(.search) {
                            NavigationLink {
                                SourceSearchView(entry: store.entry(for: item))
                            } label: {
                                Label("extensions_search_in", systemImage: "magnifyingglass")
                            }
                        }
                    }
                }
                if !item.manifest.settings.isEmpty {
                    settingsSection(item)
                }
                if item.compatibility.downloadSupport.allowsDownloading, item.manifest.qualityOptions.count > 1 {
                    qualitySection(item)
                }
                if let message {
                    Section { Text(verbatim: message).font(.subheadline) }
                }
                updateSection(item)
                logSection
                Section {
                    Button(role: .destructive) { confirmRemove = true } label: {
                        Label("extensions_uninstall", systemImage: "trash")
                    }
                } footer: {
                    Text("extensions_uninstall_footer")
                }
            }
        }
        .echoBackground()
        .navigationTitle(item?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: loadValues)
        .task { await reloadLog() }
        .confirmationDialog("extensions_uninstall_confirm", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("extensions_uninstall", role: .destructive) {
                guard let item else { return }
                Task {
                    await store.uninstall(item)
                    dismiss()
                }
            }
        }
    }

    private func header(_ item: InstalledExtension) -> some View {
        Section {
            HStack(spacing: 14) {
                ExtensionIcon(url: item.listing.iconURL, localID: item.id, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.name).font(.title3.weight(.semibold))
                    Text(verbatim: "\(item.id) · \(item.version)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    if let author = item.manifest.author ?? item.listing.author {
                        Text(verbatim: author).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(verbatim: item.registryName).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let summary = item.manifest.description ?? item.listing.summary {
                Text(verbatim: summary).font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func settingsSection(_ item: InstalledExtension) -> some View {
        Section {
            ForEach(item.manifest.settings) { setting in
                settingRow(setting, item)
            }
            if edited {
                Button {
                    save(item)
                } label: {
                    Label("extensions_settings_save", systemImage: "checkmark.circle.fill")
                }
            }
        } header: {
            Text("extensions_settings")
        } footer: {
            Text("extensions_settings_footer")
        }
    }

    @ViewBuilder
    private func settingRow(_ setting: ExtensionManifest.Setting, _ item: InstalledExtension) -> some View {
        let label = setting.label ?? setting.key
        let binding = Binding(get: { values[setting.key] ?? "" }, set: { values[setting.key] = $0; edited = true })
        VStack(alignment: .leading, spacing: 4) {
            if setting.isButton {
                Button {
                    run(setting.action ?? setting.key, item)
                } label: {
                    HStack {
                        Text(verbatim: label)
                        if actionRunning == setting.key || actionRunning == setting.action { Spacer(); ProgressView() }
                    }
                }
                .disabled(actionRunning != nil)
            } else if let options = setting.options, !options.isEmpty {
                Picker(selection: binding) {
                    ForEach(options, id: \.self) { Text(verbatim: $0).tag($0) }
                    if !options.contains(binding.wrappedValue) { Text(verbatim: binding.wrappedValue).tag(binding.wrappedValue) }
                } label: {
                    Text(verbatim: label)
                }
            } else if ExtensionSettings.isToggle(setting) {
                Toggle(isOn: Binding(get: { ["true", "1", "yes", "on"].contains(binding.wrappedValue.lowercased()) },
                                     set: { binding.wrappedValue = $0 ? "true" : "false" })) {
                    Text(verbatim: label)
                }
            } else {
                Text(verbatim: label + (setting.required == true ? " *" : "")).font(.caption).foregroundStyle(.secondary)
                Group {
                    if ExtensionSettings.isSecret(setting) {
                        SecureField(label, text: binding)
                    } else {
                        TextField(label, text: binding)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            if let description = setting.description {
                Text(verbatim: description).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func updateSection(_ item: InstalledExtension) -> some View {
        Section("extensions_updates") {
            if let update = store.availableUpdate(for: item) {
                Button {
                    Task {
                        do { try await store.update(item); message = nil } catch { message = error.localizedDescription }
                    }
                } label: {
                    Label(String(format: String(localized: "extensions_update_to"), update.0.version),
                          systemImage: "arrow.down.circle.fill")
                }
                .disabled(store.busy.contains(item.id))
            } else {
                Label("extensions_up_to_date", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            Text(String(format: String(localized: "extensions_installed_on"),
                        item.installed.formatted(date: .abbreviated, time: .shortened)))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var logSection: some View {
        Section {
            if log.isEmpty {
                Text("extensions_log_empty").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(log.suffix(40).reversed()) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(line.date.formatted(date: .omitted, time: .standard)) · \(line.level)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(line.level == "error" ? .red : line.level == "warn" ? .orange : .secondary)
                        Text(verbatim: line.message).font(.caption.monospaced()).lineLimit(6)
                    }
                }
            }
        } header: {
            HStack {
                Text("extensions_log")
                Spacer()
                Button {
                    Task { await reloadLog() }
                } label: { Image(systemName: "arrow.clockwise") }
            }
        }
    }

    private func loadValues() {
        guard let item, !edited else { return }
        var result: [String: String] = [:]
        for setting in item.manifest.settings where !setting.isButton {
            result[setting.key] = ExtensionSettings.value(setting, extension: item.id)
        }
        values = result
    }

    private func save(_ item: InstalledExtension) {
        for setting in item.manifest.settings where !setting.isButton {
            ExtensionSettings.set(values[setting.key] ?? "", for: setting, extension: item.id)
        }
        edited = false
        Task {
            await store.settingsChanged(item)
            message = String(localized: "extensions_settings_saved")
        }
    }

    private func qualitySection(_ item: InstalledExtension) -> some View {
        Section {
            Picker("extensions_download_quality", selection: Binding(
                get: { quality.isEmpty ? (ExtensionSettings.quality(for: item) ?? "") : quality },
                set: { quality = $0; ExtensionSettings.setQuality($0, for: item) })) {
                ForEach(item.manifest.qualityOptions, id: \.id) { option in
                    Text(verbatim: option.label ?? option.id).tag(option.id)
                }
            }
        } footer: {
            Text("extensions_download_quality_footer")
        }
    }

    private func run(_ function: String, _ item: InstalledExtension) {
        if edited { save(item) }
        actionRunning = function
        Task {
            await store.settingsChanged(item)
            do {
                message = try await ExtensionHost.shared.action(function, in: item)
            } catch {
                message = error.localizedDescription
            }
            actionRunning = nil
            await reloadLog()
        }
    }

    private func reloadLog() async {
        log = await ExtensionHost.shared.log(for: extensionID)
    }
}

// MARK: - Compatibility

struct ExtensionCompatibilityView: View {
    let compatibility: ExtensionCompatibility
    /// Downloading as it applies now, with the user's settings; the check's own judgment when nil.
    var download: ExtensionDownloadSupport? = nil

    private var downloadSupport: ExtensionDownloadSupport { download ?? compatibility.downloadSupport }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExtensionStatusTag(status: compatibility.status)
            VStack(alignment: .leading, spacing: 6) {
                capability("extensions_capability_search", supported: compatibility.features.contains(.search))
                capability("extensions_capability_metadata",
                           supported: !Set(compatibility.features).isDisjoint(with: [.track, .album, .artist]))
                capability("extensions_capability_artwork", supported: compatibility.features.contains(.artwork))
                capability("extensions_capability_lyrics", supported: compatibility.features.contains(.lyrics))
                row(String(localized: "extensions_capability_streaming"), symbol: "minus.circle", tint: .secondary,
                    detail: String(localized: "extensions_streaming_reason"))
                row(String(localized: "extensions_capability_download"), symbol: downloadSymbol, tint: downloadTint,
                    status: downloadSupport.title, detail: downloadSupport.reason)
            }
            ForEach(compatibility.notes.filter(\.isShown), id: \.self) { note in
                Label(note.message, systemImage: symbol(for: note))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func capability(_ key: String, supported: Bool) -> some View {
        row(NSLocalizedString(key, comment: ""), symbol: supported ? "checkmark.circle.fill" : "minus.circle",
            tint: supported ? .green : .secondary,
            status: NSLocalizedString(supported ? "extensions_capability_supported" : "extensions_capability_unsupported", comment: ""))
    }

    private func row(_ title: String, symbol: String, tint: Color, status: String? = nil, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: title).font(.subheadline)
                    Spacer(minLength: 8)
                    if let status { Text(verbatim: status).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                }
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private var downloadSymbol: String {
        switch downloadSupport {
        case .direct: return "arrow.down.circle.fill"
        case .needsAuthentication: return "person.badge.key"
        case .needsRuntimeFeatures: return "exclamationmark.triangle"
        case .notPermitted: return "hand.raised"
        case .fileOnly, .unavailable: return "minus.circle"
        }
    }

    private var downloadTint: Color {
        switch downloadSupport {
        case .direct: return .green
        case .needsAuthentication: return .orange
        case .needsRuntimeFeatures, .notPermitted: return .red
        case .fileOnly, .unavailable: return .secondary
        }
    }

    private func symbol(for note: ExtensionCompatibility.Note) -> String {
        switch note {
        case .missingRuntimeFeatures: return "exclamationmark.triangle"
        case .scriptFailed, .nothingUsable, .searchFailed: return "xmark.octagon"
        case .searchWorked: return "checkmark.circle"
        case .searchEmpty: return "questionmark.circle"
        case .downloadNotAllowed, .downloadWithoutURL: return "arrow.down.circle.dotted"
        case .needsSettings: return "gearshape"
        }
    }
}

private extension ExtensionCompatibility.Note {
    /// Download notes from older checks are covered by the download row.
    var isShown: Bool {
        switch self {
        case .downloadNotAllowed, .downloadWithoutURL: return false
        default: return true
        }
    }
}

struct ExtensionStatusTag: View {
    let status: ExtensionCompatibility.Status

    var body: some View {
        switch status {
        case .compatible: ExtensionTag(text: String(localized: "extensions_status_compatible"), tint: .green)
        case .partial: ExtensionTag(text: String(localized: "extensions_status_partial"), tint: .orange)
        case .incompatible: ExtensionTag(text: String(localized: "extensions_status_incompatible"), tint: .red)
        }
    }
}

struct ExtensionTag: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

struct ExtensionIcon: View {
    let url: URL?
    let localID: String?
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let localID, let image = UIImage(contentsOfFile: ExtensionFiles.icon(for: localID).path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    placeholder
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
    }

    private var placeholder: some View {
        Image(systemName: "puzzlepiece.extension.fill")
            .foregroundStyle(.indigo)
            .frame(width: size, height: size)
            .background(Color.indigo.opacity(0.12))
    }
}

// MARK: - Browsing an extension

/// A song from a source, with its download button.
struct SourceTrackRow: View {
    let entry: SourceEntry
    let track: SourceTrack
    let resolving: Bool
    let queued: Bool
    let download: () -> Void
    @State private var showInfo = false
    @State private var previewPlayer: AVPlayer?
    @State private var previewLoading = false
    @State private var previewError: String?

    private var supportsDeferredPreview: Bool {
        entry.installed?.manifest.requiredRuntimeFeatures.contains("deferredPreview@1") == true
    }

    var body: some View {
        HStack(spacing: 10) {
            CatalogArtwork(url: track.artworkURL, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).font(.headline).lineLimit(1)
                Text(track.artist).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    if let album = track.album { Text(album).lineLimit(1) }
                    if let duration = track.duration {
                        Text(verbatim: Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                    }
                    if let format = track.format, !format.isEmpty {
                        Text(verbatim: format.uppercased())
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if supportsDeferredPreview {
                previewButton
            }
            downloadButton
        }
        .onDisappear {
            previewPlayer?.pause()
            previewPlayer = nil
        }
        .alert("Preview unavailable", isPresented: Binding(
            get: { previewError != nil },
            set: { if !$0 { previewError = nil } }
        )) {
            Button("OK", role: .cancel) { previewError = nil }
        } message: {
            Text(previewError ?? "")
        }
        .contextMenu {
            if entry.installed != nil {
                Button { showInfo = true } label: { Label("extensions_track_info", systemImage: "info.circle") }
            }
        }
        .sheet(isPresented: $showInfo) {
            if let installed = entry.installed {
                NavigationStack { SourceTrackInfoView(installed: installed, track: track) }
            }
        }
    }

    private var previewButton: some View {
        Button {
            if let previewPlayer {
                previewPlayer.pause()
                self.previewPlayer = nil
                return
            }
            guard let installed = entry.installed, !previewLoading else { return }
            previewLoading = true
            Task {
                defer { previewLoading = false }
                do {
                    guard let url = try await ExtensionHost.shared.resolvePreview(track, in: installed) else {
                        previewError = "This extension did not return an allowed preview URL."
                        return
                    }
                    let player = AVPlayer(url: url)
                    previewPlayer = player
                    player.play()
                } catch {
                    previewError = error.localizedDescription
                }
            }
        } label: {
            if previewLoading {
                ProgressView()
            } else {
                Image(systemName: previewPlayer == nil ? "play.circle" : "stop.circle")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(previewLoading)
        .accessibilityLabel(Text(previewPlayer == nil ? "Play preview" : "Stop preview"))
    }

    @ViewBuilder
    private var downloadButton: some View {
        if MusicLibraryManager.shared.songMatching(title: track.title, artist: track.artist) != nil {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityLabel(Text("catalog_downloaded"))
        } else if queued {
            Image(systemName: "clock.fill")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("catalog_queued"))
        } else if resolving {
            ProgressView()
        } else {
            Button(action: download) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("sources_download"))
        }
    }
}

/// An album, artist or playlist in a result list.
struct SourceItemRow: View {
    let item: SourceTrack

    var body: some View {
        HStack(spacing: 12) {
            CatalogArtwork(url: item.artworkURL, size: 48)
                .clipShape(item.kind == .artist ? AnyShape(Circle()) : AnyShape(Rectangle()))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline).lineLimit(1)
                let detail = [item.artist.isEmpty ? nil : item.artist, item.releaseDate.map { String($0.prefix(4)) },
                              item.trackCount.map { String(format: String(localized: "extensions_track_count"), $0) }]
                    .compactMap { $0 }
                if !detail.isEmpty {
                    Text(verbatim: detail.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// An album or playlist with its songs, or an artist with their albums.
struct SourceCollectionView: View {
    let entry: SourceEntry
    let installed: InstalledExtension
    let item: SourceTrack
    @State private var collection: ExtensionResults.Collection?
    @State private var loading = true
    @State private var error: String?
    @State private var resolving: Set<String> = []
    @State private var queued: Set<String> = []

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CatalogArtwork(url: collection?.item.artworkURL ?? item.artworkURL, size: 88)
                        .clipShape(item.kind == .artist ? AnyShape(Circle()) : AnyShape(Rectangle()))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: collection?.item.title ?? item.title).font(.title3.weight(.semibold))
                        let artist = collection?.item.artist ?? item.artist
                        if !artist.isEmpty { Text(verbatim: artist).foregroundStyle(.secondary) }
                        if let date = collection?.item.releaseDate ?? item.releaseDate {
                            Text(verbatim: date).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if loading { ProgressView("catalog_loading") }
            if let error {
                Section {
                    Text(verbatim: error).foregroundStyle(.secondary)
                    Button("catalog_retry") { Task { await load() } }
                }
            }
            if let collection {
                if !collection.tracks.isEmpty {
                    Section {
                        ForEach(collection.tracks) { track in
                            SourceTrackRow(entry: entry, track: track, resolving: resolving.contains(track.id),
                                           queued: queued.contains(track.id)) {
                                Task { await download(track) }
                            }
                        }
                    } header: {
                        HStack {
                            Text("catalog_songs")
                            Spacer()
                            Button("extensions_download_all") {
                                Task { for track in collection.tracks where !queued.contains(track.id) { await download(track) } }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
                if !collection.albums.isEmpty {
                    Section("extensions_results_album") {
                        ForEach(collection.albums) { album in
                            NavigationLink {
                                SourceCollectionView(entry: entry, installed: installed, item: album)
                            } label: {
                                SourceItemRow(item: album)
                            }
                        }
                    }
                }
            }
        }
        .echoBackground()
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if collection == nil { await load() } }
    }

    private func load() async {
        loading = true
        error = nil
        do {
            let host = ExtensionHost.shared
            collection = item.kind == .artist
                ? try await host.artist(item, in: installed)
                : try await host.collection(item, in: installed)
            if collection == nil { error = String(localized: "extensions_nothing_found") }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func download(_ track: SourceTrack) async {
        resolving.insert(track.id)
        await SourceDownload.queue(track, from: entry)
        resolving.remove(track.id)
        queued.insert(track.id)
    }
}

/// What the extension knows about one song (`getTrack`).
struct SourceTrackInfoView: View {
    let installed: InstalledExtension
    let track: SourceTrack
    @Environment(\.dismiss) private var dismiss
    @State private var detail: SourceTrack?
    @State private var error: String?

    var body: some View {
        List {
            let shown = detail ?? track
            Section {
                HStack {
                    Spacer()
                    CatalogArtwork(url: shown.artworkURL, size: 180)
                    Spacer()
                }
            }
            Section {
                row("extensions_info_title", shown.title)
                row("extensions_info_artist", shown.artist)
                row("extensions_info_album", shown.album)
                row("extensions_info_duration", shown.duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) })
                row("extensions_info_release", shown.releaseDate)
                row("extensions_info_isrc", shown.isrc)
                row("extensions_info_id", shown.trackID)
            }
            if let error {
                Section { Text(verbatim: error).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(track.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("action_done") { dismiss() } }
        }
        .task {
            guard installed.compatibility.features.contains(.track) else { return }
            do {
                detail = try await ExtensionHost.shared.track(installed, id: track.trackID, sourceKey: track.sourceKey)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func row(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title) { Text(verbatim: value).textSelection(.enabled) }
        }
    }
}
