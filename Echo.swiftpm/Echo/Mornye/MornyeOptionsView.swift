import SwiftUI
import UIKit

// ============================================================
// MARK: - Options
// ============================================================
//
// Mornye's sources: repositories, the extensions they offer, and which
// extension searches and which downloads. Changes here are Mornye's own
// settings, so Mornye's screens show the same.

struct MornyeOptionsView: View {

    @State private var downloader = MornyeDownloader.shared
    @State private var newRepository = ""
    @State private var addingRepository = false
    @State private var busy: Set<String> = []
    @State private var error: String?
    @State private var catalogQuery = ""
    @State private var confirmRemoval: MornyeRepository?

    /// The repository offered for adding with one tap.
    static let suggestedRepository = "https://raw.githubusercontent.com/zarzet/SpotiFLAC-Extension/main/registry.json"

    var body: some View {

        let overview = downloader.overview

        List {

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let overview {
                defaultsSection(overview)
                repositoriesSection(overview)
                installedSection(overview)
                catalogSection(overview)
            } else {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 24)
                }
            }
        }
        .animation(.snappy(duration: 0.25), value: overview?.extensions.map(\.id))
        .animation(.snappy(duration: 0.25), value: overview?.repositories.map(\.id))
        .echoBackground()
        .navigationTitle("mornye_options")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await run("refresh") { _ = try await downloader.loadOverview(refresh: true) } }
        .task { await run("load") { _ = try await downloader.loadOverview() } }
        .confirmationDialog(
            "mornye_remove_repository",
            isPresented: Binding(get: { confirmRemoval != nil }, set: { if !$0 { confirmRemoval = nil } }),
            presenting: confirmRemoval
        ) { repository in
            Button("fetchqueueview_remove", role: .destructive) {
                Task { await run(repository.id) { try await downloader.removeRepository(repository.url) } }
            }
        } message: { repository in
            Text(repository.title)
        }
    }

    // MARK: Search and download

    @ViewBuilder
    private func defaultsSection(_ overview: MornyeOverview) -> some View {
        Section {
            if overview.searchProviders.isEmpty {
                LabeledContent("mornye_search_provider") {
                    Text("mornye_none").foregroundStyle(.secondary)
                }
            } else {
                Picker("mornye_search_provider", selection: Binding(
                    get: { overview.searchProvider ?? "" },
                    set: { id in Task { await run("search") { try await downloader.setSearchProvider(id.isEmpty ? nil : id) } } }
                )) {
                    ForEach(overview.searchProviders) { Text($0.name).tag($0.id) }
                }
            }

            if overview.downloadServices.isEmpty {
                LabeledContent("mornye_download_service") {
                    Text("mornye_none").foregroundStyle(.secondary)
                }
            } else {
                Picker("mornye_download_service", selection: Binding(
                    get: { overview.downloadService },
                    set: { id in Task { await run("download") { try await downloader.setDownloadService(id) } } }
                )) {
                    ForEach(overview.downloadServices) { Text($0.name).tag($0.id) }
                }
            }

            // Echo's own choice (Fetch options), not a Mornye setting.
            Toggle(isOn: Binding(
                get: { !FetchSettings.shared.alwaysDefault },
                set: { FetchSettings.shared.alwaysDefault = !$0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("mornye_ask_each_time")
                    Text("mornye_ask_each_time_detail")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("mornye_defaults")
        } footer: {
            Text("mornye_defaults_footer")
        }
    }

    // MARK: Repositories

    @ViewBuilder
    private func repositoriesSection(_ overview: MornyeOverview) -> some View {
        Section {
            ForEach(overview.repositories) { repository in
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(.teal)
                        .frame(width: 32, height: 32)
                        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(repository.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let error = repository.error, !error.isEmpty {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        } else {
                            Text(String(format: EchoLocalization.string("mornye_extension_count"), repository.count))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if busy.contains(repository.id) { ProgressView() }
                }
                .swipeActions {
                    Button("fetchqueueview_remove", systemImage: "trash", role: .destructive) {
                        confirmRemoval = repository
                    }
                }
                .contextMenu {
                    Button("mornye_copy_link", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = repository.url
                    }
                    Button("fetchqueueview_remove", systemImage: "trash", role: .destructive) {
                        confirmRemoval = repository
                    }
                }
            }

            if !overview.repositories.contains(where: { Self.sameURL($0.url, Self.suggestedRepository) }) {
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(.teal)
                        .frame(width: 32, height: 32)
                        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "SpotiFLAC Extension")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text("mornye_suggested_repository")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if busy.contains(Self.suggestedRepository) {
                        ProgressView()
                    } else {
                        Button("mornye_add") {
                            Task { await run(Self.suggestedRepository) { await addRepository(Self.suggestedRepository) } }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                }
                .contextMenu {
                    Button("mornye_copy_link", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = Self.suggestedRepository
                    }
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.teal)
                TextField("mornye_repository_placeholder", text: $newRepository)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .onSubmit { Task { await addRepository() } }
                if addingRepository {
                    ProgressView()
                } else if newRepository.isEmpty {
                    Button("mornye_paste") {
                        newRepository = UIPasteboard.general.string ?? ""
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                } else {
                    Button("mornye_add") { Task { await addRepository() } }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("mornye_repositories")
        } footer: {
            Text("mornye_repositories_footer")
        }
    }

    // MARK: Installed

    @ViewBuilder
    private func installedSection(_ overview: MornyeOverview) -> some View {
        if !overview.extensions.isEmpty {
            Section {
                ForEach(overview.extensions) { item in
                    NavigationLink {
                        MornyeExtensionView(extensionID: item.id)
                    } label: {
                        MornyeExtensionRow(item: item, busy: busy.contains(item.id)) { enabled in
                            Task { await run(item.id) { try await downloader.setEnabled(item.id, enabled) } }
                        }
                    }
                    .swipeActions {
                        Button("fetchqueueview_remove", systemImage: "trash", role: .destructive) {
                            Task { await run(item.id) { try await downloader.remove(item.id) } }
                        }
                        if item.hasUpdate {
                            Button("mornye_update", systemImage: "arrow.down.circle") {
                                Task { await run(item.id) { _ = try await downloader.update(item.id) } }
                            }
                            .tint(.blue)
                        }
                    }
                }
            } header: {
                HStack {
                    Text("mornye_installed")
                    Spacer()
                    if overview.updatesAvailable > 0 {
                        Button(String(format: EchoLocalization.string("mornye_update_all"), overview.updatesAvailable)) {
                            Task { await updateAll(overview) }
                        }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    // MARK: Catalog

    @ViewBuilder
    private func catalogSection(_ overview: MornyeOverview) -> some View {
        let installed = Set(overview.extensions.map(\.id))
        let available = overview.catalog.filter { !installed.contains($0.id) }
        let term = catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = term.isEmpty ? available : available.filter {
            $0.name.localizedCaseInsensitiveContains(term) || $0.summary.localizedCaseInsensitiveContains(term)
                || $0.tags.contains { $0.localizedCaseInsensitiveContains(term) }
        }

        if !available.isEmpty {
            Section {
                if available.count > 6 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("mornye_filter_extensions", text: $catalogQuery)
                            .autocorrectionDisabled()
                    }
                }
                ForEach(shown) { entry in
                    HStack(spacing: 12) {
                        MornyeIcon(path: nil, url: entry.iconURL, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                if !entry.version.isEmpty {
                                    Text(entry.version)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Text(entry.summary.isEmpty ? entry.registryName : entry.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            if entry.requiresNewerApp {
                                Text("mornye_requires_newer")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                        Spacer(minLength: 0)
                        if busy.contains(entry.id) {
                            ProgressView()
                        } else {
                            Button("mornye_install") {
                                Task { await run(entry.id) { _ = try await downloader.install(entry) } }
                            }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .disabled(entry.requiresNewerApp)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("mornye_available")
            }
        } else if overview.repositories.isEmpty {
            Section {
                ContentUnavailableView(
                    "mornye_no_repositories",
                    systemImage: "shippingbox",
                    description: Text("mornye_no_repositories_description")
                )
            }
        }
    }

    // MARK: Actions

    private func addRepository(_ link: String? = nil) async {
        let url = (link ?? newRepository).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty, !addingRepository else { return }
        addingRepository = true
        defer { addingRepository = false }
        do {
            if let problem = try await downloader.addRepository(url) {
                error = problem
            } else {
                error = nil
                if link == nil { newRepository = "" }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func sameURL(_ a: String, _ b: String) -> Bool {
        func key(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .replacingOccurrences(of: "http://", with: "https://")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return key(a) == key(b)
    }

    private func updateAll(_ overview: MornyeOverview) async {
        for item in overview.extensions where item.hasUpdate {
            await run(item.id) { _ = try await downloader.update(item.id) }
        }
    }

    private func run(_ id: String, _ action: () async throws -> Void) async {
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            try await action()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct MornyeExtensionRow: View {

    let item: MornyeExtension
    let busy: Bool
    let setEnabled: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            MornyeIcon(path: item.iconPath, size: 40)
                .opacity(item.isEnabled ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if item.hasUpdate {
                        Text("mornye_update")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue, in: Capsule())
                    }
                }
                if let error = item.error, !error.isEmpty {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text(item.capabilities)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView()
            } else {
                Toggle("", isOn: Binding(get: { item.isEnabled }, set: setEnabled))
                    .labelsHidden()
            }
        }
        .padding(.vertical, 2)
    }
}


// ============================================================
// MARK: - Extension
// ============================================================

/// One extension: on or off, its settings (as Mornye defines them), update
/// and remove.
struct MornyeExtensionView: View {

    let extensionID: String

    @State private var downloader = MornyeDownloader.shared
    @State private var fields: [MornyeSettingField] = []
    @State private var values: [String: MornyeSettingValue] = [:]
    @State private var loaded = false
    @State private var saving = false
    @State private var working = false
    @State private var message: String?
    @State private var error: String?
    @State private var changed = false
    @Environment(\.dismiss) private var dismiss

    private var item: MornyeExtension? {
        downloader.overview?.extensions.first { $0.id == extensionID }
    }

    var body: some View {
        List {
            if let item {
                Section {
                    HStack(spacing: 14) {
                        MornyeIcon(path: item.iconPath, size: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.title3.bold())
                            Text(item.version.isEmpty ? item.id : "\(item.version) · \(item.id)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(item.capabilities)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)

                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Toggle("mornye_enabled", isOn: Binding(
                        get: { item.isEnabled },
                        set: { enabled in Task { await perform { try await downloader.setEnabled(item.id, enabled) } } }
                    ))
                }

                if let message {
                    Section {
                        Label(message, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.secondary)
                    }
                }

                if !fields.isEmpty {
                    Section("mornye_settings") {
                        ForEach(fields) { field in settingRow(field, of: item) }
                    }
                } else if !loaded && item.settingsCount > 0 {
                    Section { ProgressView() }
                }

                Section {
                    if item.hasUpdate {
                        Button("mornye_update", systemImage: "arrow.down.circle") {
                            Task { await perform { _ = try await downloader.update(item.id) } }
                        }
                    }
                    Button("mornye_remove_extension", systemImage: "trash", role: .destructive) {
                        Task {
                            await perform { try await downloader.remove(item.id) }
                            dismiss()
                        }
                    }
                }
                .disabled(working)
            }
        }
        .echoBackground()
        .navigationTitle(item?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if changed {
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView() } else { Text("mornye_save").bold() }
                }
            }
        }
        .task { await loadSettings() }
        .animation(.snappy, value: changed)
    }

    @ViewBuilder
    private func settingRow(_ field: MornyeSettingField, of item: MornyeExtension) -> some View {
        let binding = Binding<MornyeSettingValue>(
            get: { values[field.key] ?? MornyeSettingValue(field) },
            set: { values[field.key] = $0; changed = true; message = nil }
        )
        VStack(alignment: .leading, spacing: 4) {
            switch field.type {
            case "bool", "boolean", "switch", "toggle":
                Toggle(field.label, isOn: binding.bool)
            case "select", "dropdown", "choice", "enum":
                Picker(field.label, selection: binding.text) {
                    ForEach(field.options, id: \.self) { Text($0).tag($0) }
                }
            case "action", "button":
                Button(field.label) {
                    Task {
                        await perform {
                            let result = try await downloader.runAction(field.action ?? field.key, of: item.id)
                            message = result
                        }
                    }
                }
            default:
                if !field.options.isEmpty {
                    Picker(field.label, selection: binding.text) {
                        ForEach(field.options, id: \.self) { Text($0).tag($0) }
                    }
                } else {
                    LabeledContent(field.label) {
                        Group {
                            if field.isSecret {
                                SecureField(field.label, text: binding.text)
                            } else {
                                TextField(field.label, text: binding.text)
                                    .keyboardType(["number", "int", "integer", "double"].contains(field.type) ? .decimalPad : .default)
                            }
                        }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                }
            }
            if let description = field.description, !description.isEmpty {
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadSettings() async {
        do {
            let loadedFields = try await downloader.settings(of: extensionID)
            fields = loadedFields
            values = Dictionary(loadedFields.map { ($0.key, MornyeSettingValue($0)) }, uniquingKeysWith: { first, _ in first })
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var payload: [String: Any] = [:]
        for field in fields where !["action", "button"].contains(field.type) {
            guard let value = values[field.key] else { continue }
            payload[field.key] = value.payload(for: field)
        }
        do {
            if try await downloader.saveSettings(of: extensionID, values: payload) {
                changed = false
                error = nil
                message = EchoLocalization.string("mornye_saved")
            } else {
                error = EchoLocalization.string("mornye_downloader_failed")
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func perform(_ action: () async throws -> Void) async {
        working = true
        defer { working = false }
        do {
            try await action()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// A setting's value while it is being edited.
struct MornyeSettingValue: Equatable {
    var bool: Bool
    var text: String

    init(_ field: MornyeSettingField) {
        switch field.value {
        case let value as String:
            text = value
            bool = value.lowercased() == "true"
        case let value as NSNumber:
            text = value.stringValue
            bool = value.boolValue
        default:
            text = field.options.first ?? ""
            bool = false
        }
        if ["bool", "boolean", "switch", "toggle"].contains(field.type) {
            text = bool ? "true" : "false"
        }
    }

    func payload(for field: MornyeSettingField) -> Any {
        switch field.type {
        case "bool", "boolean", "switch", "toggle": return bool
        case "number", "double": return Double(text.replacingOccurrences(of: ",", with: ".")) ?? text
        case "int", "integer": return Int(text) ?? text
        default: return text
        }
    }
}
