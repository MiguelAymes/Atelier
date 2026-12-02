import SwiftUI
import AppKit
import AtelierCore

struct InspectorView: View {
    @Bindable var model: LibraryModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                EyebrowLabel("INSPECTOR")
                Spacer()
                Text(model.selectedIDs.isEmpty ? "" : "\(model.selectedIDs.count) SELECTED")
                    .font(.panelCount).foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, PanelMetrics.margin).padding(.top, PanelMetrics.headerInset).padding(.bottom, 24)
            if model.selectedIDs.count > 1 {
                multiSelection
            } else if let asset = model.selectedAsset {
                // `.id` resets the editing state per asset; the opacity
                // transition softens the panel swap as selection moves.
                AssetInspector(model: model, asset: asset).id(asset.id)
                    .transition(.opacity)
            } else {
                emptyState
            }
        }
        .frame(maxHeight: .infinity)
        .background(palette.sidebar)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.selectedAsset?.id)
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "rectangle.and.text.magnifyingglass").font(.system(size: 29, weight: .ultraLight)).foregroundStyle(palette.accent)
                Text("The details make the difference.").font(.system(size: 20, design: .serif)).multilineTextAlignment(.center)
                Text("Select an asset to see its details,\nadd tags, and leave a note.")
                    .font(.panelBody).foregroundStyle(palette.secondary).multilineTextAlignment(.center).lineSpacing(4)
            }.padding(25)
            Spacer()
            VStack(alignment: .leading, spacing: 9) {
                EyebrowLabel("A LITTLE SHORTCUT")
                Text("Select an asset. Press Space.\nSee the bigger picture.")
                    .font(.panelBody).foregroundStyle(palette.secondary).lineSpacing(5)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous))
            .padding(.horizontal, PanelMetrics.margin).padding(.bottom, 16)
        }
    }

    private var multiSelection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let selected = model.assets.filter { model.selectedIDs.contains($0.id) }
                if !selected.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(selected.prefix(4)) { asset in
                            ThumbnailView(asset: asset, repository: model.repository, revision: model.thumbnailRevision)
                                .aspectRatio(1, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                                .accessibilityHidden(true)
                        }
                        if selected.count > 4 {
                            ZStack {
                                RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).fill(palette.canvas)
                                Text("+\(selected.count - 4)").font(.panelCount).foregroundStyle(palette.secondary)
                            }.aspectRatio(1, contentMode: .fill)
                        }
                    }
                }
                Text("\(model.selectedIDs.count) assets").font(.system(size: 25, design: .serif))
                Text("⌘-click to select individual assets.\n⇧-click to select a range.")
                    .font(.panelBody).foregroundStyle(palette.secondary).lineSpacing(4)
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
            }
            .padding(.horizontal, PanelMetrics.margin).padding(.bottom, 24)
        }
    }
}

struct AssetInspector: View {
    @Bindable var model: LibraryModel
    let asset: Asset
    @State private var name: String
    @State private var tags: [String]
    @State private var notes: String
    @State private var descriptionText: String
    @State private var suggestedName: String?
    @State private var nameSuggestionError: String?
    @State private var isSuggestingName = false
    @State private var nameSuggestionTask: Task<Void, Never>?
    @FocusState private var focusedField: Field?
    enum Field { case name, notes, caption }

    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    init(model: LibraryModel, asset: Asset) {
        self.model = model
        self.asset = asset
        _name = State(initialValue: asset.name)
        _tags = State(initialValue: asset.tags)
        _notes = State(initialValue: asset.notes)
        _descriptionText = State(initialValue: asset.descriptionText ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Identity: what this asset is.
                ThumbnailView(asset: asset, repository: model.repository, revision: model.thumbnailRevision)
                    .frame(height: 180).frame(maxWidth: .infinity)
                    .background(palette.canvas)
                    .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous))
                    .onTapGesture { model.preview(asset) }
                    .help("Click to preview")
                    .accessibilityLabel("Preview \(asset.name)")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.preview(asset) }
                nameSection

                Divider()

                // Organize: where it lives and how it's found.
                VStack(alignment: .leading, spacing: 16) {
                    categorySection
                    ratingSection
                    tagsSection
                    foldersSection
                }

                Divider()

                // Understand: generated and derived knowledge.
                VStack(alignment: .leading, spacing: 16) {
                    descriptionSection
                    colorSection
                }

                Divider()

                // Provenance: where it came from, as filed.
                VStack(alignment: .leading, spacing: 16) {
                    SourceDetailsView(model: model, asset: asset).id(asset.id)
                    fileDetailsSection
                }

                Divider()

                notesSection
                actionsSection
            }
            .padding(.horizontal, PanelMetrics.margin)
            .padding(.bottom, 24)
        }
        .onChange(of: notes) { _, _ in commit(.notes) }
        .onChange(of: name) { _, _ in commit(.name) }
        .onChange(of: descriptionText) { _, _ in commit(.caption) }
        .onChange(of: asset.tags) { _, value in tags = value }
        .onChange(of: asset.descriptionText) { _, value in if focusedField != .caption { descriptionText = value ?? "" } }
        .onChange(of: asset.name) { _, value in if focusedField != .name { name = value } }
        .onChange(of: asset.notes) { _, value in if focusedField != .notes { notes = value } }
        .onDisappear { nameSuggestionTask?.cancel() }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                EyebrowLabel("NAME")
                Spacer()
                if asset.kind == .image && !asset.isTrashed {
                    Button { requestNameSuggestion() } label: {
                        Label(isSuggestingName ? "Suggesting…" : "Suggest with AI", systemImage: "sparkles")
                            .font(.panelFootnote)
                    }
                    .buttonStyle(PressScale()).foregroundStyle(palette.accent)
                    .disabled(isSuggestingName || model.isOrganizing)
                    .accessibilityLabel("Suggest image name with AI")
                }
            }
            TextField("Asset name", text: $name).font(.panelDisplay)
                .textFieldStyle(.plain).focused($focusedField, equals: .name).onSubmit { commit(.name) }
            if let suggestedName {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Suggested: \(suggestedName)").font(.panelBody).foregroundStyle(palette.ink)
                        .textSelection(.enabled)
                    HStack(spacing: 12) {
                        Button("Use name") { name = suggestedName; self.suggestedName = nil }
                            .buttonStyle(.bordered).controlSize(.small)
                        Button("Dismiss") { self.suggestedName = nil }.buttonStyle(.link).font(.panelFootnote)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
            }
            if let nameSuggestionError {
                Text(nameSuggestionError).font(.panelFootnote).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Text("\(asset.fileExtension) · \(asset.sizeLabel)").font(.panelFootnote).foregroundStyle(palette.secondary)
                Spacer()
                Button { model.mutate(asset.id) { $0.isFavorite.toggle() } } label: {
                    Image(systemName: asset.isFavorite ? "heart.fill" : "heart").font(.system(size: 15))
                        .symbolEffect(.bounce, value: asset.isFavorite)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                }.buttonStyle(PressScale()).foregroundStyle(palette.accent).hoverWash()
                    .help(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites")
                    .accessibilityLabel(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites")
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowLabel("CATEGORY")
            Picker("Category", selection: Binding(get: { asset.category ?? "Uncategorized" }, set: { category in
                model.mutate(asset.id) { $0.category = category }
            })) {
                ForEach(model.categories, id: \.self) { category in Text(category).tag(category) }
            }.labelsHidden()
        }
    }

    private var ratingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowLabel("RATING")
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        model.mutate(asset.id) { $0.rating = (asset.rating == star ? 0 : star) }
                    } label: {
                        Image(systemName: star <= asset.rating ? "star.fill" : "star")
                            .font(.system(size: 12))
                            .foregroundStyle(star <= asset.rating ? palette.accent : palette.secondary)
                            .symbolEffect(.bounce, value: star <= asset.rating)
                            .padding(3)
                    }.buttonStyle(PressScale())
                        .help("Rate \(star)\(star == 1 ? "star" : "stars") · click the current rating to clear")
                        .accessibilityLabel("\(star) \(star == 1 ? "star" : "stars")")
                }
                Spacer()
            }
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowLabel("TAGS")
            TagTokenField(tags: Binding(
                get: { tags },
                set: { tags = $0; commitTagTokens() }
            ), onFilter: { tag in model.toggleTag(tag) })
            Text("Type a tag and press Return. Click a tag to add it to the filter.").font(.panelFootnote).foregroundStyle(palette.secondary)
        }
    }

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            if folders.isEmpty { Text("No folder yet").font(.panelBody).foregroundStyle(palette.secondary) }
            ForEach(folders) { folder in
                FolderRow(model: model, asset: asset, folder: folder)
            }
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                EyebrowLabel("DESCRIPTION")
                Spacer()
                Button { model.organize(ids: [asset.id]) } label: {
                    Label(model.processingID == asset.id ? "Analyzing…" : asset.analysis == nil ? "Generate with AI" : "Analyze again", systemImage: "sparkles")
                        .font(.panelFootnote)
                }
                .buttonStyle(PressScale()).foregroundStyle(palette.accent)
                .disabled(model.processingID == asset.id || asset.isTrashed)
                .help("Generate labels and a description with AI")
                .accessibilityLabel("Generate labels and description with AI")
            }
            TextField("A description will appear after analysis", text: $descriptionText, axis: .vertical)
                .font(.panelBody).lineLimit(4...12).textFieldStyle(.plain)
                .focused($focusedField, equals: .caption)
                .inspectorField()
            if let error = asset.analysisError {
                Text(error).font(.panelFootnote).foregroundStyle(.red).textSelection(.enabled)
            } else if let analysis = asset.analysis {
                Text("\(analysis.engine) · \(analysis.analyzedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.panelFootnote).foregroundStyle(palette.secondary)
                if let warning = analysis.warning { Text(warning).font(.panelFootnote).foregroundStyle(palette.secondary) }
            }
        }
    }

    private var colorSection: some View {
        Group {
            if let hexes = asset.colorHexes, !hexes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    EyebrowLabel("COLORS")
                    HStack(spacing: 7) {
                        ForEach(hexes.prefix(6), id: \.self) { hex in
                            ColorSwatch(hex: hex, selected: model.colorFilterHex == hex, accuracy: model.colorAccuracy) {
                                model.colorFilterGrayscale = false
                                model.colorFilterHex = hex
                            }
                        }
                    }
                    Text("Click a color to find images like it.").font(.panelFootnote).foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private var fileDetailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowLabel("FILE DETAILS")
            if let width = asset.width, let height = asset.height { property("Dimensions", value: "\(width) × \(height)") }
            if let path = asset.originalPath {
                property("Storage", value: FileManager.default.fileExists(atPath: path) ? "Referenced" : "Referenced · missing")
            } else {
                property("Storage", value: "Library copy")
            }
            property("Added", value: asset.added.formatted(.relative(presentation: .named)))
            Text(asset.originalName).font(.panelCount).foregroundStyle(palette.secondary)
                .textSelection(.enabled).lineLimit(3)
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowLabel("NOTES")
            TextField("What caught your eye?", text: $notes, axis: .vertical)
                .font(.panelBody).lineLimit(4...9).textFieldStyle(.plain)
                .focused($focusedField, equals: .notes)
                .inspectorField()
        }
    }

    private var actionsSection: some View {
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
                        Image(systemName: "trash").font(.system(size: 12))
                            .padding(.horizontal, 6).padding(.vertical, 4)
                    }.buttonStyle(PressScale()).foregroundStyle(palette.secondary).hoverWash()
                        .help("Move to Trash").accessibilityLabel("Move to Trash")
                }
            }.font(.panelFootnote)
        }
    }

    private func property(_ label: String, value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(palette.secondary)
            Spacer()
            Text(value).textSelection(.enabled)
        }.font(.panelFootnote)
    }

    private func commitTagTokens() {
        let cleaned = Array(Set(tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        guard var current = model.assets.first(where: { $0.id == asset.id }), current.tags != cleaned else { return }
        current.tags = cleaned
        model.update(current)
    }

    private func commit(_ field: Field) {
        guard var current = model.assets.first(where: { $0.id == asset.id }) else { return }
        switch field {
        case .name:
            let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, current.name != value else { return }
            current.name = value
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

/// One folder membership row. The remove control discloses on hover, the way
/// Finder tags do; it stays present for VoiceOver regardless.
private struct FolderRow: View {
    let model: LibraryModel
    let asset: Asset
    let folder: AssetFolder
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        HStack {
            Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(palette.accent)
            Text(folder.name).font(.panelBody).lineLimit(1)
            Spacer()
            Button { model.mutate(asset.id) { $0.folderIDs.remove(folder.id) } } label: {
                Image(systemName: "xmark").font(.system(size: 9))
            }.buttonStyle(PressScale())
                .foregroundStyle(palette.secondary)
                .opacity(hovering ? 1 : 0)
                .help("Remove from \(folder.name)")
                .accessibilityLabel("Remove from \(folder.name)")
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(hovering ? palette.canvas : Color.clear,
                    in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
    }
}

/// One dominant-color swatch: click filters the library by that color; hover
/// grows it slightly so the affordance reads before the click.
private struct ColorSwatch: View {
    let hex: String
    let selected: Bool
    let accuracy: Int
    let action: () -> Void
    @Environment(\.palette) private var palette
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Circle().fill(Color(hex: hex)).frame(width: 17, height: 17)
                .overlay(Circle().stroke(selected ? palette.accent : palette.line,
                    lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(PressScale())
        .scaleEffect(hovering ? 1.12 : 1)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help("Show images with this color (accuracy \(accuracy))")
        .accessibilityLabel("Filter by color \(hex)")
    }
}
