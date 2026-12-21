import SwiftUI
import AppKit
import AtelierCore
import UniformTypeIdentifiers

/// One editable category row. `id` stays fixed while the name is edited, so
/// the text field keeps focus; `original` is the configured category the row
/// was opened with (nil for rows added this session) and drives the asset
/// migration computed at save time.
private struct CategoryRow: Identifiable {
    let id = UUID()
    var name: String
    var original: String?
}

private struct CategoryReorderDelegate: DropDelegate {
    let itemID: UUID
    @Binding var rows: [CategoryRow]
    func dropEntered(info: DropInfo) {
        guard let source = info.itemProviders(for: [.text]).first else { return }
        source.loadObject(ofClass: NSString.self) { object, _ in
            guard let idString = object as? String, let sourceID = UUID(uuidString: idString) else { return }
            DispatchQueue.main.async {
                guard let from = rows.firstIndex(where: { $0.id == sourceID }),
                      let to = rows.firstIndex(where: { $0.id == itemID }), from != to else { return }
                withAnimation { rows.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to) }
            }
        }
    }
    func performDrop(info: DropInfo) -> Bool { true }
}

enum AtelierSettingsSection: String, CaseIterable, Identifiable {
    case importStorage, watchedFolders, organization, categories, appearance

    var id: Self { self }

    var title: String {
        switch self {
        case .importStorage: "Import & storage"
        case .watchedFolders: "Watched folders"
        case .organization: "AI & organization"
        case .categories: "Categories"
        case .appearance: "Appearance"
        }
    }

    var detail: String {
        switch self {
        case .importStorage: "Choose how Atelier stores and organizes new imports."
        case .watchedFolders: "Keep folders connected and bring in new files automatically."
        case .organization: "Choose a provider and write instructions for labels, descriptions, and names."
        case .categories: "Create, rename, and reorder the categories in your library."
        case .appearance: "Preview your theme and colors before saving."
        }
    }

    var symbol: String {
        switch self {
        case .importStorage: "tray.and.arrow.down"
        case .watchedFolders: "folder.badge.gearshape"
        case .organization: "sparkles"
        case .categories: "square.stack"
        case .appearance: "paintpalette"
        }
    }
}

struct AutomationSettingsView: View {
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var section: AtelierSettingsSection
    @State private var saveError: String?
    @State private var draft: AutomationSettings
    @State private var categoryRows: [CategoryRow]
    @State private var newCategory = ""
    @State private var categoryNotice = ""
    @State private var pendingDeletion: CategoryRow?
    @State private var connectionStatus = ""
    @State private var checking = false
    @State private var saving = false
    @State private var installedModels: [String] = []
    @State private var remoteModels: [ProviderModel] = []
    @State private var apiKey = ""
    @State private var hasSavedKey = false
    @State private var accounts: [ChatGPTAccountInfo] = []
    @State private var login = ChatGPTLoginFlow()
    @State private var initialAppearance: AutomationSettings?
    @State private var savedAppearance = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: LibraryModel, initialSection: AtelierSettingsSection = .importStorage) {
        self.model = model
        _section = State(initialValue: initialSection)
        _draft = State(initialValue: model.automationSettings)
        _categoryRows = State(initialValue: model.automationSettings.validCategories.map { CategoryRow(name: $0, original: $0) })
        _initialAppearance = State(initialValue: model.appearance)
    }

    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }
    private var selectedAccount: ChatGPTAccountInfo? { accounts.first { $0.id == draft.chatGPTAccountID } }
    private var connection: Binding<APIConnectionSettings> {
        Binding(get: { draft.connection(for: draft.engine) }, set: { draft.setConnection($0, for: draft.engine) })
    }
    private var uploadsAllowed: Binding<Bool> {
        Binding(get: { draft.connection(for: draft.engine).uploadsApproved(for: draft.engine) }, set: { allowed in
            var value = draft.connection(for: draft.engine)
            value.approvedImageDestination = allowed ? try? value.endpoint(for: draft.engine).absoluteString : nil
            draft.setConnection(value, for: draft.engine)
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                navigation
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(section.title).font(.system(size: 28, weight: .medium, design: .serif))
                                .accessibilityAddTraits(.isHeader)
                            Text(section.detail).font(.system(size: 12))
                                .foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: section.symbol)
                            .font(.system(size: 23, weight: .light)).foregroundStyle(palette.accent)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 26).padding(.top, 25).padding(.bottom, 18)
                    Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 26)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 15) {
                            switch section {
                            case .importStorage: importControls
                            case .watchedFolders: WatchedFoldersView(model: model, embedded: true)
                            case .organization: organizationControls
                            case .categories: categoryControls
                            case .appearance: appearanceControls
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26).padding(.vertical, 20)
                    }
                    .defaultScrollAnchor(.top)
                    .id(section)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 474)
            Divider()
            footer
        }
        .frame(width: 830)
        .background(palette.canvas).foregroundStyle(palette.ink).tint(palette.accent)
        .environment(\.palette, palette)
        .buttonStyle(WatchButtonStyle())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: palette)
        .preferredColorScheme(model.effectiveColorScheme)
        .disabled(model.isOrganizing)
        .interactiveDismissDisabled(saving)
        .task { await refreshAccounts(); refreshKeyStatus() }
        .onDisappear {
            login.cancel(); apiKey = ""
            // Cancelled or dismissed without saving: undo the live theme preview.
            if !savedAppearance, let initialAppearance { model.previewAppearance(initialAppearance) }
        }
        .onChange(of: draft.colorSchemeName) { _, _ in model.previewAppearance(draft) }
        .onChange(of: draft.backgroundHex) { _, _ in model.previewAppearance(draft) }
        .onChange(of: draft.accentHex) { _, _ in model.previewAppearance(draft) }
        .onChange(of: draft.textHex) { _, _ in model.previewAppearance(draft) }
        .onChange(of: draft.engine) { _, _ in
            login.cancel(); apiKey = ""; remoteModels = []; installedModels = []; connectionStatus = ""; refreshKeyStatus()
        }
        .onChange(of: login.connectedAccount) { _, account in
            guard let account else { return }
            draft.chatGPTAccountID = account.id
            Task { await refreshAccounts(); if account.hasPlanAccess { await fetchChatGPTModels() } }
        }
        .onChange(of: connection.wrappedValue.baseURL) { _, _ in apiKey = ""; refreshKeyStatus(); remoteModels = []; connectionStatus = "" }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Settings")
                .font(.system(size: 20, weight: .medium, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 10).padding(.bottom, 16)

            ForEach(AtelierSettingsSection.allCases) { item in
                Button {
                    section = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).frame(width: 17)
                            .foregroundStyle(item == section ? palette.accent : palette.secondary)
                        Text(item.title).font(.system(size: 13, weight: item == section ? .medium : .regular))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 35)
                    .contentShape(Rectangle())
                    .background(item == section ? palette.selected : .clear,
                                in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
                }
                .buttonStyle(.plain)
                .modifier(HoverWash())
                .accessibilityAddTraits(item == section ? .isSelected : [])
                .accessibilityIdentifier("settings.section.\(item.rawValue)")
            }
        }
        .padding(.horizontal, 13).padding(.top, 25)
        .frame(width: 186, height: 474, alignment: .topLeading)
        .background(palette.sidebar)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: section)
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.circle")
                    .font(.panelBody).foregroundStyle(.orange).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button("Cancel", role: .cancel) {
                login.cancel()
                if let initialAppearance { model.previewAppearance(initialAppearance) }
                dismiss()
            }
            .disabled(saving)
            Button { save() } label: {
                OperationButtonLabel(title: saving ? "Saving…" : "Save settings",
                                     symbol: "checkmark", state: saving ? .working : .idle)
            }
            .buttonStyle(WatchButtonStyle(primary: true))
            .keyboardShortcut(.defaultAction)
            .disabled(saving || checking || login.isSigningIn)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(palette.sidebar)
    }

    private func settingsGroupTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private var importControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            WatchChoiceRow(title: "Automatically organize new imports",
                           detail: "Generate labels, descriptions, and categories with the provider selected in AI & organization.",
                           selected: $draft.automaticOnImport)
            WatchChoiceRow(title: "Copy imported files into the library",
                           detail: "Store a copy in Atelier. When off, Atelier references each original in its existing location.",
                           selected: Binding(get: { draft.copyImports ?? false }, set: { draft.copyImports = $0 }))
            Divider().padding(.vertical, 4)
            ThumbnailStorageView(model: model)
        }
    }

    private var organizationControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                settingsGroupTitle("Provider")
                Picker("AI provider", selection: $draft.engine) {
                    ForEach(AnalysisEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if draft.engine == .chatGPT { chatGPTControls }
                else if draft.engine.usesAPIKey { apiControls }
                else if draft.engine == .ollama { ollamaControls }
                else {
                    Text("Apple Vision detects subjects and readable text. Descriptions are factual recognition summaries; custom instructions require a language model.")
                        .font(.panelBody).foregroundStyle(palette.secondary).lineSpacing(3)
                }
                if !connectionStatus.isEmpty {
                    HStack(alignment: .top, spacing: 7) {
                        if checking { StatusIndicator(state: .working) }
                        Text(connectionStatus).font(.panelBody).foregroundStyle(palette.secondary).textSelection(.enabled)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                if draft.engine != .appleVision {
                    VStack(alignment: .leading, spacing: 8) {
                        settingsGroupTitle("Organization instructions")
                        TextEditor(text: $draft.customInstructions)
                            .font(.system(size: 12))
                            .scrollContentBackground(.hidden)
                            .frame(height: 100)
                            .inspectorField(fill: palette.sidebar)
                            .overlay(alignment: .topLeading) {
                                if draft.customInstructions.isEmpty {
                                    Text("What should the model focus on?")
                                        .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                        .padding(.horizontal, 13).padding(.vertical, 11)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    settingsGroupTitle("Image naming instructions")
                    TextEditor(text: Binding(
                        get: { draft.namingInstructions ?? "" },
                        set: { draft.namingInstructions = $0 }
                    ))
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                    .frame(height: 70)
                    .inspectorField(fill: palette.sidebar)
                    .overlay(alignment: .topLeading) {
                        if (draft.namingInstructions ?? "").isEmpty {
                            Text("For example: Use 2–6 words, emphasizing the subject and style.")
                                .font(.system(size: 12)).foregroundStyle(palette.secondary)
                                .padding(.horizontal, 13).padding(.vertical, 11)
                                .allowsHitTesting(false)
                        }
                    }
                    Text(draft.engine == .appleVision
                         ? "Built-in recognition suggests names from detected subjects. Naming instructions require a language model."
                         : "Used when you click Suggest with AI in an image’s inspector. The original filename stays the same.")
                        .font(.panelFootnote).foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Color theme", selection: Binding(get: { draft.colorSchemeName ?? "system" }, set: { draft.colorSchemeName = $0 })) {
                Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
            }.pickerStyle(.segmented)
            colorRow(
                title: "Background",
                description: "Main window background. Panels and selection derive matching shades.",
                defaultHex: draft.colorSchemeName == "light" ? "#F9F8F4" : "#202220",
                selection: $draft.backgroundHex
            )
            colorRow(
                title: "Accent",
                description: "Buttons, links, favorites, and selection highlights.",
                defaultHex: "#4C634D",
                selection: $draft.accentHex
            )
            colorRow(
                title: "Text",
                description: "Primary text color. A choice that would be unreadable on the theme background falls back to the theme ink.",
                defaultHex: "#2B302B",
                selection: $draft.textHex
            )
        }
    }

    private var categoryControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach($categoryRows) { $row in
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        TextField("Category name", text: $row.name)
                            .textFieldStyle(.plain)
                            .onSubmit { commitRename($row) }
                        Button { requestDelete(row) } label: {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(PressScale()).foregroundStyle(palette.secondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                        .help("Delete category")
                        .accessibilityLabel("Delete category \(row.name)")
                    }
                    .padding(7).background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                    .onDrag { NSItemProvider(object: row.id.uuidString as NSString) }
                    .onDrop(of: [.text], delegate: CategoryReorderDelegate(itemID: row.id, rows: $categoryRows))
                }
                HStack {
                    TextField("Add a category", text: $newCategory)
                        .textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                    Button("Add") {
                        let value = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !value.isEmpty else { return }
                        if categoryRows.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(value) == .orderedSame }) {
                            categoryNotice = "A category named “\(value)” already exists."
                        } else {
                            categoryRows.append(CategoryRow(name: value, original: nil)); newCategory = ""; categoryNotice = ""
                        }
                    }
                }
                if !categoryNotice.isEmpty {
                    Text(categoryNotice).font(.panelFootnote).foregroundStyle(.red)
                }
                Text("The model chooses from these categories. Rename inline, drag to reorder, or delete. Saving moves assets from deleted categories to Uncategorized; renames carry their assets over.")
                    .font(.panelFootnote).foregroundStyle(palette.secondary)
            }
            .alert("Delete category?", isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
            )) {
                Button("Delete", role: .destructive) {
                    if let pendingDeletion { categoryRows.removeAll { $0.id == pendingDeletion.id } }
                    pendingDeletion = nil
                }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: {
                let name = pendingDeletion.map { $0.original ?? $0.name } ?? ""
                Text("“\(name)” is used by \(assetCount(for: name)) \(assetCount(for: name) == 1 ? "asset" : "assets"). Saving will move \(assetCount(for: name) == 1 ? "it" : "them") to Uncategorized.")
            }
            Button("Restore default categories") {
                let existing = Set(categoryRows.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                for name in AutomationSettings.defaultCategories where !existing.contains(name.lowercased()) {
                    categoryRows.append(CategoryRow(name: name, original: name))
                }
                categoryNotice = ""
            }
                .buttonStyle(.link).font(.panelBody)
        }
    }

    private var chatGPTControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !accounts.isEmpty {
                Picker("ChatGPT account", selection: Binding(get: { draft.chatGPTAccountID ?? "" }, set: { value in
                    draft.chatGPTAccountID = value.isEmpty ? nil : value; remoteModels = []; connectionStatus = ""
                })) {
                    Text("Choose an account").tag("")
                    ForEach(accounts) { account in Text(account.label + (account.signedIn ? "" : " · signed out")).tag(account.id) }
                }
            }
            HStack {
                Button(login.isSigningIn ? "Waiting for browser…" : "Continue with ChatGPT") { login.start(accountID: draft.chatGPTAccountID) }
                    .buttonStyle(.borderedProminent).disabled(login.isSigningIn || checking)
                if login.isSigningIn { Button("Cancel sign-in") { login.cancel() } }
                else if !accounts.isEmpty {
                    Button("Add account") { login.start(accountID: nil) }
                    if selectedAccount?.signedIn == true { Button("Sign out") { signOut() } }
                }
            }
            if !login.status.isEmpty { Text(login.status).font(.panelBody).foregroundStyle(palette.secondary) }
            Text("Your browser handles sign-in and consent. Eligible ChatGPT plan usage follows your account’s limits; signing in alone does not authorize image processing.")
                .font(.panelBody).foregroundStyle(palette.secondary)
            HStack {
                TextField("Model from your ChatGPT catalog", text: Binding(get: { draft.chatGPTModel ?? "" }, set: { draft.chatGPTModel = $0 }))
                    .textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                if !remoteModels.isEmpty {
                    Menu("Models") { ForEach(remoteModels) { item in Button(item.name) { draft.chatGPTModel = item.id } } }
                }
                Button(checking ? "Checking…" : "Load models") { Task { await fetchChatGPTModels() } }
                    .disabled(checking || login.isSigningIn || selectedAccount?.signedIn != true)
            }
            Toggle("Allow image previews and organization instructions to be sent to OpenAI", isOn: Binding(
                get: { draft.allowChatGPTImageUploads == true }, set: { draft.allowChatGPTImageUploads = $0 }))
                .font(.panelBody)
            Link("Manage ChatGPT usage and limits", destination: URL(string: "https://chatgpt.com/settings/usage")!).font(.panelBody)
        }
    }

    private var apiControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.engine == .compatible {
                TextField("API base URL, for example https://your-provider.example/v1", text: connection.baseURL).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
            }
            HStack {
                SecureField(hasSavedKey ? "API key saved in Keychain · leave blank to keep" : "API key", text: $apiKey)
                    .textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                if hasSavedKey { Button("Remove key") { removeKey() } }
            }
            HStack {
                TextField("Image-capable model ID", text: connection.model).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                if !remoteModels.isEmpty {
                    Menu("Models") { ForEach(remoteModels) { item in Button(item.name) { var value = connection.wrappedValue; value.model = item.id; connection.wrappedValue = value } } }
                }
                Button(checking ? "Checking…" : "Check connection") { checkAPIConnection() }.disabled(checking)
            }
            if draft.engine == .anthropic {
                TextField("Workspace ID, if your key requires one", text: connection.workspaceID).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
            }
            Toggle("Allow image previews and instructions to be sent to \(destinationName)", isOn: uploadsAllowed).font(.panelBody)
            Text("API keys are stored in macOS Keychain. Requests use your provider’s API account and may incur API charges. The connection check lists models without uploading images.")
                .font(.panelBody).foregroundStyle(palette.secondary)
            HStack {
                if draft.engine == .openAI { Link("Get an OpenAI API key", destination: URL(string: "https://platform.openai.com/api-keys")!) }
                if draft.engine == .anthropic {
                    Link("Get a Claude API key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                }
            }.font(.panelBody)
            if draft.engine == .anthropic {
                Text("Claude.ai subscription login is not offered to third-party apps. Use a Claude API key for this connection.")
                    .font(.panelFootnote).foregroundStyle(palette.secondary)
            }
        }
    }
    private var destinationName: String {
        (try? connection.wrappedValue.endpoint(for: draft.engine).host) ?? draft.engine.title
    }
    private var ollamaControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Vision model", text: $draft.model).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                if !installedModels.isEmpty { Menu("Installed") { ForEach(installedModels, id: \.self) { name in Button(name) { draft.model = name; connectionStatus = "" } } } }
                Button(checking ? "Checking…" : "Check model") { checkOllama() }.disabled(checking)
            }
            Text("Ollama must be running with an image-capable local model. Images stay on this Mac.").font(.panelBody).foregroundStyle(palette.secondary)
        }
    }

    /// One labeled custom-color row: swatch, what it controls, the system
    /// color picker, an editable hex field, and a reset to the default.
    /// The picker and the hex field edit the same value, and both preview
    /// live through the existing appearance onChange chain.
    private func colorRow(title: String, description: String, defaultHex: String, selection: Binding<String?>) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)
                .fill(Color(hex: selection.wrappedValue ?? defaultHex))
                .frame(width: 26, height: 18)
                .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 11, weight: .medium))
                Text(description).font(.panelFootnote).foregroundStyle(palette.secondary)
            }
            Spacer()
            ColorPicker(title, selection: Binding(
                get: { Color(hex: selection.wrappedValue ?? defaultHex) },
                set: { selection.wrappedValue = hexString(from: $0) ?? selection.wrappedValue }
            ), supportsOpacity: false).labelsHidden()
            TextField(defaultHex, text: Binding(
                get: { selection.wrappedValue ?? defaultHex },
                set: { selection.wrappedValue = $0 }
            ))
            .textFieldStyle(.plain).font(.system(size: 11, design: .monospaced))
            .frame(width: 88).padding(6)
            .background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
            Button("Reset") { selection.wrappedValue = nil }
                .buttonStyle(.link).font(.panelFootnote)
                .help("Back to \(defaultHex)")
        }
    }

    private func hexString(from color: Color) -> String? {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = Int((ns.redComponent * 255).rounded())
        let g = Int((ns.greenComponent * 255).rounded())
        let b = Int((ns.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private func assetCount(for category: String) -> Int {
        model.assets.filter { $0.category == category }.count
    }

    /// Validates a renamed row on submit: trims, rejects empty and duplicate
    /// names (case-insensitive, matching `validCategories`), reverting on rejection.
    private func commitRename(_ row: Binding<CategoryRow>) {
        let trimmed = row.wrappedValue.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let clashes = categoryRows.contains {
            $0.id != row.wrappedValue.id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if trimmed.isEmpty {
            if let original = row.wrappedValue.original {
                row.wrappedValue.name = original
                categoryNotice = "Category names can’t be empty."
            } else {
                categoryRows.removeAll { $0.id == row.wrappedValue.id }
                categoryNotice = "Removed the empty category."
            }
        } else if clashes {
            row.wrappedValue.name = row.wrappedValue.original ?? trimmed
            categoryNotice = "A category named “\(trimmed)” already exists."
        } else {
            row.wrappedValue.name = trimmed
            categoryNotice = ""
        }
    }

    /// Deleting a configured category asks for confirmation only when assets
    /// still carry its original name; those are the ones Save will move to
    /// Uncategorized. Rows added this session have no assets to migrate.
    private func requestDelete(_ row: CategoryRow) {
        if let original = row.original, assetCount(for: original) > 0 {
            pendingDeletion = row
        } else {
            categoryRows.removeAll { $0.id == row.id }
        }
    }

    private func refreshAccounts() async {
        do { accounts = try await ChatGPTAccounts.shared.accounts() }
        catch { connectionStatus = error.localizedDescription }
    }
    private func refreshKeyStatus() {
        hasSavedKey = false
        guard draft.engine.usesAPIKey, let id = try? connection.wrappedValue.credentialID(for: draft.engine) else { return }
        do { hasSavedKey = try ProviderSecrets().read(id) != nil }
        catch { connectionStatus = error.localizedDescription }
    }
    private func currentAPIKey() throws -> String {
        let entered = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !entered.isEmpty { return entered }
        return try ProviderSecrets().apiKey(for: connection.wrappedValue, engine: draft.engine)
    }
    private func storeEnteredKey() throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        try ProviderSecrets().write(Data(key.utf8), account: connection.wrappedValue.credentialID(for: draft.engine))
        apiKey = ""; hasSavedKey = true
    }
    private func removeKey() {
        do { try ProviderSecrets().remove(connection.wrappedValue.credentialID(for: draft.engine)); apiKey = ""; hasSavedKey = false; connectionStatus = "API key removed from Keychain." }
        catch { connectionStatus = error.localizedDescription }
    }
    private func checkAPIConnection() {
        let engine = draft.engine
        let value = connection.wrappedValue
        let key: String
        do { key = try currentAPIKey() }
        catch { connectionStatus = error.localizedDescription; return }
        checking = true; connectionStatus = "Checking the provider’s model catalog…"
        Task {
            defer { checking = false }
            do {
                let models = try await RemoteVisionClient().models(engine: engine, connection: value, credential: key)
                guard draft.engine == engine, connection.wrappedValue.baseURL == value.baseURL else { return }
                remoteModels = models
                connectionStatus = "Connected. Choose an image-capable model; the catalog alone does not verify inference support."
            } catch { if draft.engine == engine { connectionStatus = error.localizedDescription } }
        }
    }
    private func fetchChatGPTModels() async {
        guard let accountID = draft.chatGPTAccountID else { return }
        checking = true
        defer { checking = false }
        do {
            let token = try await ChatGPTAccounts.shared.accessToken(accountID: accountID)
            let models = try await RemoteVisionClient().models(engine: .chatGPT, connection: .defaults(for: .openAI), credential: token)
            guard draft.chatGPTAccountID == accountID else { return }
            remoteModels = models
            if draft.chatGPTModel?.isEmpty != false || !models.contains(where: { $0.id == draft.chatGPTModel }) { draft.chatGPTModel = models.first?.id }
            connectionStatus = models.isEmpty ? "No models were listed for this account." : "Loaded your ChatGPT model catalog. A completed organization request verifies access."
        } catch { connectionStatus = error.localizedDescription }
    }
    private func signOut() {
        guard let accountID = draft.chatGPTAccountID else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                let revoked = try await ChatGPTAccounts.shared.signOut(accountID: accountID)
                draft.allowChatGPTImageUploads = false; remoteModels = []
                await refreshAccounts()
                connectionStatus = revoked ? "Signed out. Your registration is retained for reconnection." : "Signed out locally. Remote revocation could not be confirmed; disconnect Atelier in ChatGPT settings."
            } catch { connectionStatus = error.localizedDescription }
        }
    }
    private func checkOllama() {
        checking = true; connectionStatus = "Checking the local Ollama server…"
        Task {
            defer { checking = false }
            do {
                let client = LocalVisionClient()
                installedModels = try await client.models()
                try await client.validate(model: draft.model)
                connectionStatus = "Ready. \(draft.model) can read images locally."
            } catch { connectionStatus = error.localizedDescription }
        }
    }
    private func save() {
        saveError = nil
        do {
            if draft.engine.usesAPIKey {
                _ = try connection.wrappedValue.endpoint(for: draft.engine)
                if uploadsAllowed.wrappedValue && connection.wrappedValue.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ProviderError.missingModel }
                if uploadsAllowed.wrappedValue { _ = try currentAPIKey() }
                try storeEnteredKey()
            }
            if draft.engine == .chatGPT && draft.allowChatGPTImageUploads == true {
                guard selectedAccount?.signedIn == true, selectedAccount?.hasPlanAccess == true else { throw ProviderError.signIn("Connect a ChatGPT account with plan permission first.") }
                guard draft.chatGPTModel?.isEmpty == false else { throw ProviderError.missingModel }
            }
            saving = true
            var seen = Set<String>()
            let finalNames = categoryRows.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "Uncategorized" && seen.insert($0.lowercased()).inserted }
                .map { String($0.prefix(80)) }
            draft.categories = finalNames
            // Configured categories from the opened settings that no row
            // survives with are deletions; rows whose final name differs
            // from their original are renames. Both migrate assets on save.
            var renames: [String: String] = [:]
            var presentOriginals = Set<String>()
            for row in categoryRows {
                guard let original = row.original else { continue }
                let finalName = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !finalName.isEmpty, finalName != "Uncategorized" else { continue }
                presentOriginals.insert(original)
                if original != finalName { renames[original] = finalName }
            }
            let deletions = Set(model.automationSettings.validCategories).subtracting(presentOriginals)
            Task {
                do {
                    try await model.commitSettings(draft)
                    savedAppearance = true
                    model.migrateCategories(renames: renames, deletions: Array(deletions))
                    dismiss()
                } catch {
                    saveError = error.localizedDescription
                }
                saving = false
            }
        } catch { saveError = error.localizedDescription }
    }
}
