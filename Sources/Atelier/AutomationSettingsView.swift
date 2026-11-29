import SwiftUI
import AtelierCore
import UniformTypeIdentifiers

struct CategoryReorderDelegate: DropDelegate {
    let item: String
    @Binding var categories: String
    func dropEntered(info: DropInfo) {
        guard let source = info.itemProviders(for: [.text]).first else { return }
        source.loadObject(ofClass: NSString.self) { object, _ in
            guard let sourceName = object as? String else { return }
            DispatchQueue.main.async {
                var rows = categories.components(separatedBy: .newlines)
                guard let from = rows.firstIndex(of: sourceName), let to = rows.firstIndex(of: item), from != to else { return }
                rows.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
                categories = rows.joined(separator: "\n")
            }
        }
    }
    func performDrop(info: DropInfo) -> Bool { true }
}

struct AutomationSettingsView: View {
    let model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AutomationSettings
    @State private var categoryNames: String
    @State private var newCategory = ""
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

    init(model: LibraryModel) {
        self.model = model
        _draft = State(initialValue: model.automationSettings)
        _categoryNames = State(initialValue: model.automationSettings.validCategories.joined(separator: "\n"))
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
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Automatic organization").font(.system(size: 27, design: .serif))
                    Text(draft.engine.usesRemoteProcessing ? "Choose an account or API provider for visual organization." : "Labels, descriptions, and categories. All on this Mac.")
                        .font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                Spacer()
                Image(systemName: "sparkles").font(.system(size: 25, weight: .light)).foregroundStyle(palette.accent)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Toggle("Automatically organize new imports", isOn: $draft.automaticOnImport)
                    Picker("AI provider", selection: $draft.engine) {
                        ForEach(AnalysisEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    if draft.engine == .chatGPT { chatGPTControls }
                    else if draft.engine.usesAPIKey { apiControls }
                    else if draft.engine == .ollama { ollamaControls }
                    else {
                        Text("Apple Vision detects subjects and readable text. Descriptions are factual recognition summaries; custom instructions require a language model.")
                            .font(.system(size: 11)).foregroundStyle(palette.secondary).lineSpacing(3)
                    }
                    if !connectionStatus.isEmpty { Text(connectionStatus).font(.system(size: 11)).foregroundStyle(palette.secondary).textSelection(.enabled) }
                    if draft.engine != .appleVision {
                        VStack(alignment: .leading, spacing: 8) {
                            EyebrowLabel("ORGANIZATION INSTRUCTIONS")
                        TextField("What should the model focus on?", text: $draft.customInstructions, axis: .vertical)
                                .lineLimit(3...5).textFieldStyle(.plain).padding(9).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        EyebrowLabel("APPEARANCE")
                        Picker("Color theme", selection: Binding(get: { draft.colorSchemeName ?? "system" }, set: { draft.colorSchemeName = $0 })) {
                            Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                        }.pickerStyle(.segmented)
                        TextField("Accent color (hex, e.g. #4C634D)", text: Binding(get: { draft.accentHex ?? "#4C634D" }, set: { draft.accentHex = $0 }))
                            .textFieldStyle(.plain).padding(9).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 6))
                        TextField("Text color (hex, e.g. #2B302B)", text: Binding(get: { draft.textHex ?? "#2B302B" }, set: { draft.textHex = $0 }))
                            .textFieldStyle(.plain).padding(9).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 6))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        EyebrowLabel("CATEGORIES · DRAG TO REORDER")
                        ForEach(categoryNames.components(separatedBy: .newlines).filter { !$0.isEmpty }, id: \.self) { category in
                            HStack { Image(systemName: "line.3.horizontal").foregroundStyle(.secondary); Text(category); Spacer() }
                                .padding(7).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
                                .onDrag { NSItemProvider(object: category as NSString) }
                                .onDrop(of: [.text], delegate: CategoryReorderDelegate(item: category, categories: $categoryNames))
                        }
                        HStack { TextField("Add a category", text: $newCategory).textFieldStyle(.roundedBorder)
                            Button("Add") { let value = newCategory.trimmingCharacters(in: .whitespacesAndNewlines); if !value.isEmpty { categoryNames += "\n\(value)"; newCategory = "" } } }
                        Text("The model chooses from these categories. Uncertain results stay Uncategorized. You can change any result in the inspector.")
                            .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    }
                    Text("Existing notes and hand-written descriptions are preserved. Organizing existing assets starts from the Organize menu.")
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                }.padding(.trailing, 4)
            }.frame(maxHeight: 600)
            Divider()
            HStack {
                Button("Restore default categories") { categoryNames = AutomationSettings.defaultCategories.joined(separator: "\n") }
                    .buttonStyle(.link).font(.system(size: 11))
                Spacer()
                Button("Cancel", role: .cancel) {
                    login.cancel()
                    if let initialAppearance { model.previewAppearance(initialAppearance) }
                    dismiss()
                }
                Button(saving ? "Saving…" : "Save settings") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(saving || checking || login.isSigningIn)
            }
        }
        .padding(28).frame(width: 640)
        .background(palette.canvas).foregroundStyle(palette.ink).tint(palette.accent)
        .preferredColorScheme(model.effectiveColorScheme)
        .disabled(model.isOrganizing)
        .task { await refreshAccounts(); refreshKeyStatus() }
        .onDisappear {
            login.cancel(); apiKey = ""
            // Cancelled or dismissed without saving: undo the live theme preview.
            if !savedAppearance, let initialAppearance { model.previewAppearance(initialAppearance) }
        }
        .onChange(of: draft.colorSchemeName) { _, _ in model.previewAppearance(draft) }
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
            if !login.status.isEmpty { Text(login.status).font(.system(size: 11)).foregroundStyle(palette.secondary) }
            Text("Your browser handles sign-in and consent. Eligible ChatGPT plan usage follows your account’s limits; signing in alone does not authorize image processing.")
                .font(.system(size: 11)).foregroundStyle(palette.secondary)
            HStack {
                TextField("Model from your ChatGPT catalog", text: Binding(get: { draft.chatGPTModel ?? "" }, set: { draft.chatGPTModel = $0 }))
                    .textFieldStyle(.roundedBorder)
                if !remoteModels.isEmpty {
                    Menu("Models") { ForEach(remoteModels) { item in Button(item.name) { draft.chatGPTModel = item.id } } }
                }
                Button(checking ? "Checking…" : "Load models") { Task { await fetchChatGPTModels() } }
                    .disabled(checking || login.isSigningIn || selectedAccount?.signedIn != true)
            }
            Toggle("Allow image previews and organization instructions to be sent to OpenAI", isOn: Binding(
                get: { draft.allowChatGPTImageUploads == true }, set: { draft.allowChatGPTImageUploads = $0 }))
                .font(.system(size: 11))
            Link("Manage ChatGPT usage and limits", destination: URL(string: "https://chatgpt.com/settings/usage")!).font(.system(size: 11))
        }
    }

    private var apiControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if draft.engine == .compatible {
                TextField("API base URL, for example https://your-provider.example/v1", text: connection.baseURL).textFieldStyle(.roundedBorder)
            }
            HStack {
                SecureField(hasSavedKey ? "API key saved in Keychain · leave blank to keep" : "API key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                if hasSavedKey { Button("Remove key") { removeKey() } }
            }
            HStack {
                TextField("Image-capable model ID", text: connection.model).textFieldStyle(.roundedBorder)
                if !remoteModels.isEmpty {
                    Menu("Models") { ForEach(remoteModels) { item in Button(item.name) { var value = connection.wrappedValue; value.model = item.id; connection.wrappedValue = value } } }
                }
                Button(checking ? "Checking…" : "Check connection") { checkAPIConnection() }.disabled(checking)
            }
            if draft.engine == .anthropic {
                TextField("Workspace ID, if your key requires one", text: connection.workspaceID).textFieldStyle(.roundedBorder)
            }
            Toggle("Allow image previews and instructions to be sent to \(destinationName)", isOn: uploadsAllowed).font(.system(size: 11))
            Text("API keys are stored in macOS Keychain. Requests use your provider’s API account and may incur API charges. The connection check lists models without uploading images.")
                .font(.system(size: 11)).foregroundStyle(palette.secondary)
            HStack {
                if draft.engine == .openAI { Link("Get an OpenAI API key", destination: URL(string: "https://platform.openai.com/api-keys")!) }
                if draft.engine == .anthropic {
                    Link("Get a Claude API key", destination: URL(string: "https://platform.claude.com/settings/keys")!)
                }
            }.font(.system(size: 11))
            if draft.engine == .anthropic {
                Text("Claude.ai subscription login is not offered to third-party apps. Use a Claude API key for this connection.")
                    .font(.system(size: 10)).foregroundStyle(palette.secondary)
            }
        }
    }
    private var destinationName: String {
        (try? connection.wrappedValue.endpoint(for: draft.engine).host) ?? draft.engine.title
    }
    private var ollamaControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Vision model", text: $draft.model).textFieldStyle(.roundedBorder)
                if !installedModels.isEmpty { Menu("Installed") { ForEach(installedModels, id: \.self) { name in Button(name) { draft.model = name; connectionStatus = "" } } } }
                Button(checking ? "Checking…" : "Check model") { checkOllama() }.disabled(checking)
            }
            Text("Ollama must be running with an image-capable local model. Images stay on this Mac.").font(.system(size: 11)).foregroundStyle(palette.secondary)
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
            savedAppearance = true
            draft.categories = categoryNames.components(separatedBy: .newlines)
            Task { await model.saveSettings(draft); saving = false; dismiss() }
        } catch { connectionStatus = error.localizedDescription }
    }
}
