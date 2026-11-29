import SwiftUI
import AppKit
import AtelierCore

struct InspectorView: View {
    @Bindable var model: LibraryModel

    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                EyebrowLabel("INSPECTOR")
                Spacer()
                Text(model.selectedIDs.isEmpty ? "" : "\(model.selectedIDs.count) SELECTED")
                    .font(.system(size: 8, design: .monospaced)).foregroundStyle(palette.secondary)
            }.padding(.horizontal, 22).padding(.top, 51).padding(.bottom, 24)
            if model.selectedIDs.count > 1 {
                multiSelection
            } else if let asset = model.selectedAsset {
                AssetInspector(model: model, asset: asset).id(asset.id)
            } else {
                Spacer()
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.and.text.magnifyingglass").font(.system(size: 29, weight: .ultraLight)).foregroundStyle(palette.accent)
                    Text("The details make the difference.").font(.system(size: 20, design: .serif)).multilineTextAlignment(.center)
                    Text("Select an asset to see its details,\nadd tags, and leave a note.")
                        .font(.system(size: 11)).foregroundStyle(palette.secondary).multilineTextAlignment(.center).lineSpacing(4)
                }.padding(25)
                Spacer()
                VStack(alignment: .leading, spacing: 9) {
                    EyebrowLabel("A LITTLE SHORTCUT")
                    Text("Select an asset. Press Space.\nSee the bigger picture.")
                        .font(.system(size: 11)).foregroundStyle(palette.secondary).lineSpacing(5)
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxHeight: .infinity).background(palette.canvas.opacity(0.8))
    }

    private var multiSelection: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "square.stack").font(.system(size: 40, weight: .ultraLight)).foregroundStyle(palette.accent)
            Text("\(model.selectedIDs.count) assets").font(.system(size: 25, design: .serif))
            Text("⌘-click to select individual assets.\n⇧-click to select a range.")
                .font(.system(size: 11)).foregroundStyle(palette.secondary).lineSpacing(4)
            if model.scope != .trash {
                Button { model.organize(ids: Array(model.selectedIDs)) } label: {
                    Label("Generate labels & descriptions", systemImage: "sparkles")
                }.buttonStyle(.bordered)
            }
            if !model.folders.isEmpty && model.scope != .trash {
                Menu("Add selection to folder") {
                    ForEach(model.folders) { folder in
                        Button(folder.name) {
                            for id in model.selectedIDs { model.mutate(id) { $0.folderIDs.insert(folder.id) } }
                        }
                    }
                }
            }
            if model.scope == .trash {
                Button("Restore assets") { model.restoreSelected() }.buttonStyle(.bordered)
            } else {
                Button("Move selection to Trash", role: .destructive) { model.trashSelected() }.buttonStyle(.bordered)
            }
            Spacer()
        }.padding(24)
    }
}

struct AssetInspector: View {
    @Bindable var model: LibraryModel
    let asset: Asset
    @State private var name: String
    @State private var tags: String
    @State private var notes: String
    @State private var descriptionText: String
    @State private var suggestedName: String?
    @State private var nameSuggestionError: String?
    @State private var isSuggestingName = false
    @State private var nameSuggestionTask: Task<Void, Never>?
    @FocusState private var focusedField: Field?
    enum Field { case name, tags, notes, caption }

    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    init(model: LibraryModel, asset: Asset) {
        self.model = model
        self.asset = asset
        _name = State(initialValue: asset.name)
        _tags = State(initialValue: asset.tags.joined(separator: ", "))
        _notes = State(initialValue: asset.notes)
        _descriptionText = State(initialValue: asset.descriptionText ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ThumbnailView(asset: asset, repository: model.repository, revision: model.thumbnailRevision)
                    .frame(height: 180).background(palette.sidebar)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .onTapGesture { model.preview(asset) }
                    .help("Click to preview")
                    .accessibilityLabel("Preview \(asset.name)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.preview(asset) }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        EyebrowLabel("NAME")
                        Spacer()
                        if asset.kind == .image && !asset.isTrashed {
                            Button { requestNameSuggestion() } label: {
                                Label(isSuggestingName ? "Suggesting…" : "Suggest with AI", systemImage: "sparkles")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(PressScale()).foregroundStyle(palette.accent)
                            .disabled(isSuggestingName || model.isOrganizing)
                            .accessibilityLabel("Suggest image name with AI")
                        }
                    }
                    TextField("Asset name", text: $name).font(.system(size: 19, weight: .regular, design: .serif))
                        .textFieldStyle(.plain).focused($focusedField, equals: .name).onSubmit { commit(.name) }
                    if let suggestedName {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Suggested: \(suggestedName)").font(.system(size: 11)).foregroundStyle(palette.ink)
                                .textSelection(.enabled)
                            HStack(spacing: 12) {
                                Button("Use name") { name = suggestedName; self.suggestedName = nil }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                Button("Dismiss") { self.suggestedName = nil }.buttonStyle(.link).font(.system(size: 10))
                            }
                        }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.sidebar, in: RoundedRectangle(cornerRadius: 5))
                    }
                    if let nameSuggestionError {
                        Text(nameSuggestionError).font(.system(size: 10)).foregroundStyle(.red).textSelection(.enabled)
                    }
                    HStack {
                        Text("\(asset.fileExtension) · \(asset.sizeLabel)").font(.system(size: 10)).foregroundStyle(palette.secondary)
                        Spacer()
                        Button { model.mutate(asset.id) { $0.isFavorite.toggle() } } label: {
                            Image(systemName: asset.isFavorite ? "heart.fill" : "heart").font(.system(size: 15))
                        }.buttonStyle(PressScale()).foregroundStyle(palette.accent)
                            .help(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                            .accessibilityLabel(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Button { model.organize(ids: [asset.id]) } label: {
                        Label(model.processingID == asset.id ? "Analyzing…" : asset.analysis == nil ? "Generate labels & description" : "Analyze again", systemImage: "sparkles")
                            .font(.system(size: 11)).frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).disabled(model.processingID == asset.id || asset.isTrashed)
                    if let error = asset.analysisError {
                        Text(error).font(.system(size: 10)).foregroundStyle(.red).textSelection(.enabled)
                    } else if let analysis = asset.analysis {
                        Text("\(analysis.engine) · \(analysis.analyzedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 9)).foregroundStyle(palette.secondary)
                        if let warning = analysis.warning { Text(warning).font(.system(size: 9)).foregroundStyle(palette.secondary) }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    EyebrowLabel("CATEGORY")
                    Picker("Category", selection: Binding(get: { asset.category ?? "Uncategorized" }, set: { category in
                        model.mutate(asset.id) { $0.category = category }
                    })) {
                        ForEach(model.categories, id: \.self) { category in Text(category).tag(category) }
                    }.labelsHidden()
                }
                if let hexes = asset.colorHexes, !hexes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        EyebrowLabel("COLORS")
                        HStack(spacing: 7) {
                            ForEach(hexes.prefix(6), id: \.self) { hex in
                                Button {
                                    model.colorFilterGrayscale = false
                                    model.colorFilterHex = hex
                                } label: {
                                    Circle().fill(Color(hex: hex)).frame(width: 17, height: 17)
                                        .overlay(Circle().stroke(model.colorFilterHex == hex ? palette.accent : palette.line,
                                            lineWidth: model.colorFilterHex == hex ? 2 : 1))
                                }
                                .buttonStyle(PressScale())
                                .help("Show images with this color (accuracy \(model.colorAccuracy))")
                                .accessibilityLabel("Filter by color \(hex)")
                            }
                        }
                        Text("Click a color to find images like it.").font(.system(size: 9)).foregroundStyle(palette.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    EyebrowLabel("DESCRIPTION")
                    TextField("A description will appear after analysis", text: $descriptionText, axis: .vertical)
                        .font(.system(size: 11)).lineLimit(4...12).textFieldStyle(.plain)
                        .focused($focusedField, equals: .caption)
                        .padding(10).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.line))
                    Text("Generated descriptions are editable and searchable.").font(.system(size: 9)).foregroundStyle(palette.secondary)
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    EyebrowLabel("RATING")
                    HStack(spacing: 8) {
                        ForEach(1...5, id: \.self) { rating in
                            Button { model.mutate(asset.id) { $0.rating = $0.rating == rating ? 0 : rating } } label: {
                                Image(systemName: asset.rating >= rating ? "star.fill" : "star")
                                    .font(.system(size: 14)).foregroundStyle(asset.rating >= rating ? palette.accent : palette.secondary.opacity(0.6))
                            }.buttonStyle(PressScale()).accessibilityLabel("\(rating) stars").help("Rate \(rating) stars; click again to clear")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    EyebrowLabel("TAGS")
                    if !asset.tags.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(asset.tags.sorted(), id: \.self) { tag in
                                Button { model.navigate(.tag(tag)) } label: {
                                    Text(tag).lineLimit(1).truncationMode(.middle).font(.system(size: 10))
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(tagChipBackground(tag), in: Capsule())
                                }
                                .buttonStyle(PressScale()).foregroundStyle(palette.ink)
                                .help("Show assets tagged “\(tag)”")
                                .accessibilityLabel("Filter by tag \(tag)")
                            }
                        }
                    }
                    TextField("Add tags, separated by commas", text: $tags, axis: .vertical)
                        .font(.system(size: 11)).lineLimit(2...5).textFieldStyle(.plain)
                        .focused($focusedField, equals: .tags).onSubmit { commit(.tags) }
                        .padding(10).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.line))
                    Text("Separate tags with commas. Press Return to save.").font(.system(size: 9)).foregroundStyle(palette.secondary)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        EyebrowLabel("FOLDERS")
                        Spacer()
                        Menu {
                            if model.folders.isEmpty { Button("Create a folder…") { model.presentNewFolder = true } }
                            ForEach(model.folders) { folder in
                                Button(folder.name) { model.mutate(asset.id) { $0.folderIDs.insert(folder.id) } }
                            }
                        } label: { Image(systemName: "plus").font(.system(size: 11)) }
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Add to folder")
                    }
                    let folders = model.folders.filter { asset.folderIDs.contains($0.id) }
                    if folders.isEmpty { Text("No folder yet").font(.system(size: 11)).foregroundStyle(palette.secondary) }
                    ForEach(folders) { folder in
                        HStack {
                            Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(palette.accent)
                            Text(folder.name).font(.system(size: 11)).lineLimit(1)
                            Spacer()
                            Button { model.mutate(asset.id) { $0.folderIDs.remove(folder.id) } } label: {
                                Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(palette.secondary)
                            }.buttonStyle(PressScale()).help("Remove from \(folder.name)").accessibilityLabel("Remove from \(folder.name)")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    EyebrowLabel("NOTES")
                    TextField("What caught your eye?", text: $notes, axis: .vertical)
                        .font(.system(size: 11)).lineLimit(4...9).textFieldStyle(.plain)
                        .focused($focusedField, equals: .notes)
                        .padding(10).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.line))
                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    EyebrowLabel("FILE DETAILS")
                    property("Format", value: asset.fileExtension)
                    if let width = asset.width, let height = asset.height { property("Dimensions", value: "\(width) × \(height)") }
                    property("Size", value: asset.sizeLabel)
                    property("Added", value: asset.added.formatted(date: .abbreviated, time: .omitted))
                    Text(asset.originalName).font(.system(size: 9, design: .monospaced)).foregroundStyle(palette.secondary)
                        .textSelection(.enabled).lineLimit(3)
                }
                VStack(spacing: 9) {
                    Button { model.preview(asset) } label: { Label("Quick Look", systemImage: "eye").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered).controlSize(.large)
                    HStack {
                        Button("Export original…") { model.export(asset) }.buttonStyle(.link)
                        Spacer()
                        if asset.isTrashed {
                            Button("Restore") { model.mutate(asset.id) { $0.isTrashed = false }; model.selectedIDs = [] }
                                .buttonStyle(.link)
                        } else {
                            Button { model.mutate(asset.id) { $0.isTrashed = true }; model.selectedIDs = [] } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(PressScale()).foregroundStyle(palette.secondary).help("Move to Trash").accessibilityLabel("Move to Trash")
                        }
                    }.font(.system(size: 10))
                }
            }.padding(.horizontal, 22).padding(.bottom, 25)
        }
        .onChange(of: notes) { _, _ in commit(.notes) }
        .onChange(of: name) { _, _ in commit(.name) }
        .onChange(of: tags) { _, _ in commit(.tags) }
        .onChange(of: descriptionText) { _, _ in commit(.caption) }
        .onChange(of: asset.tags) { _, value in if focusedField != .tags { tags = value.joined(separator: ", ") } }
        .onChange(of: asset.descriptionText) { _, value in if focusedField != .caption { descriptionText = value ?? "" } }
        .onChange(of: asset.name) { _, value in if focusedField != .name { name = value } }
        .onChange(of: asset.notes) { _, value in if focusedField != .notes { notes = value } }
        .onDisappear { nameSuggestionTask?.cancel() }
    }

    private func tagChipBackground(_ tag: String) -> Color {
        if case .tag(let active) = model.scope, active == tag { return palette.accent.opacity(0.28) }
        return palette.selected.opacity(0.6)
    }

    private func property(_ label: String, value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(palette.secondary)
            Spacer()
            Text(value).textSelection(.enabled)
        }.font(.system(size: 10))
    }

    private func commit(_ field: Field) {
        guard var current = model.assets.first(where: { $0.id == asset.id }) else { return }
        switch field {
        case .name:
            let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, current.name != value else { return }
            current.name = value
        case .tags:
            let value = Array(Set(tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
            guard current.tags.sorted() != value else { return }
            current.tags = value
        case .notes:
            guard current.notes != notes else { return }
            current.notes = notes
        case .caption:
            guard (current.descriptionText ?? "") != descriptionText else { return }
            current.descriptionText = descriptionText
        }
        model.update(current)
    }

    private func requestNameSuggestion() {
        guard !isSuggestingName else { return }
        isSuggestingName = true
        suggestedName = nil
        nameSuggestionError = nil
        nameSuggestionTask = Task {
            defer { isSuggestingName = false; nameSuggestionTask = nil }
            do {
                suggestedName = try await model.suggestName(for: asset)
            } catch is CancellationError {
                // Leaving the inspector cancels the pending suggestion.
            } catch {
                nameSuggestionError = error.localizedDescription
            }
        }
    }
}
