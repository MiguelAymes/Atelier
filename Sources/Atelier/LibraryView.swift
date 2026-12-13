import SwiftUI
import AVFoundation
import AppKit
import QuickLook
import UniformTypeIdentifiers
import AtelierCore

/// Theme colors derived from the saved appearance settings. Injected into the
/// view tree as an environment value so every view re-renders when the
/// appearance changes, including live previews from Organization Settings.
struct Palette: Equatable {
    let dark: Bool
    let canvas: Color
    let sidebar: Color
    /// Floating surfaces (palette, previews, popovers, toasts): a step above
    /// the canvas so they separate from the window behind their scrim —
    /// lighter than the background in dark mode, near-white in light mode.
    let elevated: Color
    let ink: Color
    let secondary: Color
    let accent: Color
    let onAccent: Color
    let selected: Color
    let line: Color

    init(settings: AutomationSettings?, systemDark: Bool) {
        switch settings?.colorSchemeName {
        case "dark": dark = true
        case "light": dark = false
        default: dark = systemDark
        }
        let customBackground = settings?.backgroundHex
        let canvasHex = customBackground ?? (dark ? "#202220" : "#F9F8F4")
        canvas = Color(hex: canvasHex)
        // Panels derive a matching shade from a custom background: slightly
        // lighter on dark themes, slightly darker on light ones.
        if let customBackground {
            let nudge = Self.blend(canvasHex, with: dark ? "#FFFFFF" : "#000000", amount: dark ? 0.05 : 0.035)
            sidebar = Color(hex: nudge)
        } else {
            sidebar = Color(hex: dark ? "#292C29" : "#F1EFEA")
        }
        elevated = Color(hex: Self.blend(canvasHex, with: "#FFFFFF", amount: dark ? 0.07 : 0.3))
        // Text readability is judged against the actual background, so a
        // light text choice over a light custom background falls back.
        let canvasLuminance = Self.luminance(canvasHex)
        let textHex = settings?.textHex ?? (dark ? "#ECEEEB" : "#2B302B")
        let inkHex: String
        if canvasLuminance > 0.5 && Self.luminance(textHex) > 0.6 { inkHex = "#2B302B" }
        else if canvasLuminance <= 0.5 && Self.luminance(textHex) < 0.55 { inkHex = "#ECEEEB" }
        else { inkHex = textHex }
        ink = Color(hex: inkHex)
        secondary = Color(hex: dark ? "#B0B7AB" : "#6E7069")
        let accentHex = settings?.accentHex ?? (dark ? "#A8BEA4" : "#4C634D")
        accent = Color(hex: accentHex)
        onAccent = Self.contrastingInk(for: accentHex)
        // Selection tint derives from the custom background toward its ink;
        // the built-in themes keep their tuned constants.
        if let customBackground {
            selected = Color(hex: Self.blend(canvasHex, with: inkHex, amount: 0.16))
        } else {
            selected = Color(hex: dark ? "#39443A" : "#DCE3D5")
        }
        line = (dark ? Color.white : Color.black).opacity(0.12)
    }

    private static func channels(_ hex: String) -> (Double, Double, Double)? {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard raw.count == 6, let value = UInt64(raw, radix: 16) else { return nil }
        return (Double((value >> 16) & 255), Double((value >> 8) & 255), Double(value & 255))
    }

    private static func luminance(_ hex: String) -> Double {
        guard let rgb = channels(hex) else { return 0 }
        return (rgb.0 * 0.2126 + rgb.1 * 0.7152 + rgb.2 * 0.0722) / 255
    }

    private static func contrastingInk(for hex: String) -> Color {
        guard let rgb = channels(hex) else { return .white }
        func linear(_ channel: Double) -> Double {
            let value = channel / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let light = linear(rgb.0) * 0.2126 + linear(rgb.1) * 0.7152 + linear(rgb.2) * 0.0722
        return (light + 0.05) / 0.05 >= 1.05 / (light + 0.05) ? .black : .white
    }

    private static func blend(_ base: String, with overlay: String, amount: Double) -> String {
        guard let from = channels(base), let to = channels(overlay) else { return base }
        func mix(_ a: Double, _ b: Double) -> Int { min(255, max(0, Int((a + (b - a) * amount).rounded()))) }
        return String(format: "#%02X%02X%02X", mix(from.0, to.0), mix(from.1, to.1), mix(from.2, to.2))
    }
}

@MainActor extension LibraryModel {
    /// Always resolves to a concrete scheme: the saved theme, or the live
    /// macOS appearance for "System". Passing an explicit value keeps the
    /// window from staying stuck on a previous `preferredColorScheme`
    /// override when switching back to System.
    var effectiveColorScheme: ColorScheme {
        appearance?.colorScheme ?? (systemIsDark ? .dark : .light)
    }
}

extension AutomationSettings {
    /// The SwiftUI scheme matching the saved theme; nil follows macOS.
    var colorScheme: ColorScheme? {
        switch colorSchemeName {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palette(settings: nil, systemDark: false)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Applies matchedGeometryEffect only when a namespace is provided, so
/// preview-less layouts compile without the zoom wiring.
struct ZoomMatch: ViewModifier {
    let namespace: Namespace.ID?
    let id: UUID
    let active: Bool

    func body(content: Content) -> some View {
        if let namespace {
            if active {
                content.hidden()
            } else {
                content.matchedGeometryEffect(id: id, in: namespace)
            }
        } else {
            content
        }
    }
}

enum PreviewStyle { case card, bare }

/// Card chrome for previews; bare (image viewer) drops the elevated panel so
/// letterboxed space shows the dimmed library through.
struct PreviewPanelChrome: ViewModifier {
    let style: PreviewStyle
    let palette: Palette

    func body(content: Content) -> some View {
        switch style {
        case .card:
            content
                .background(palette.elevated)
                .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerPanel, style: .continuous))
        case .bare:
            content
        }
    }
}

struct EyebrowLabel: View {
    let text: String
    @Environment(\.palette) private var palette

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.panelEyebrow).tracking(1.2).foregroundStyle(palette.secondary)
    }
}

extension Color {
    init(hex: String) {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = raw.count == 6 ? (UInt64(raw, radix: 16) ?? 0x4C634D) : 0x4C634D
        self.init(.sRGB, red: Double((value >> 16) & 255)/255, green: Double((value >> 8) & 255)/255, blue: Double(value & 255)/255, opacity: 1)
    }
}

struct LibraryView: View {
    @Bindable var model: LibraryModel
    @State private var isDropTarget = false
    @State private var browserDragSource: BrowserDragSource?
    @State private var folderName = ""
    @State private var renamingFolder: AssetFolder?
    @State private var deletingFolder: AssetFolder?
    /// Which permanent-deletion the confirmation alert applies to.
    private enum PurgeRequest { case emptyTrash, selection }
    @State private var purgeRequest: PurgeRequest?
    @FocusState private var searchFocused: Bool
    @FocusState private var gridFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var densityPill
    @Namespace private var displayModePill
    @Namespace private var previewZoom
    @State private var marquee = MarqueeGestureState()
    @State private var filterChipsWidth: CGFloat = 0
    @State private var filterFrames: [String: CGRect] = [:]
    @State private var pillModel = FilterPillModel()
    @State private var presentSaveSmart = false
    @State private var saveSmartFolderName = ""
    @State private var presentBatchRename = false
    @State private var renamePattern = "{name}"
    @State private var newMoodboardRequest: MoodboardCreationRequest?
    @AppStorage("Atelier.sidebar.categoriesExpanded") private var categoriesExpanded = true
    @AppStorage("Atelier.sidebar.foldersExpanded") private var foldersExpanded = true
    @AppStorage("Atelier.sidebar.tagsExpanded") private var tagsExpanded = true
    @State private var browserAnchor: UUID?
    @State private var scrollPosition = ScrollPosition()
    @State private var autoscrollTask: Task<Void, Never>? = nil
    @State private var cardGeometry = CardFrameStore()
    @State private var cardDrag = CardDragModel()

    init(model: LibraryModel, cardDrag: CardDragModel = CardDragModel(), sidebarDefaults: UserDefaults = .standard) {
        self.model = model
        _cardDrag = State(initialValue: cardDrag)
        _categoriesExpanded = AppStorage(wrappedValue: true, "Atelier.sidebar.categoriesExpanded", store: sidebarDefaults)
        _foldersExpanded = AppStorage(wrappedValue: true, "Atelier.sidebar.foldersExpanded", store: sidebarDefaults)
        _tagsExpanded = AppStorage(wrappedValue: true, "Atelier.sidebar.tagsExpanded", store: sidebarDefaults)
    }

    /// Reading `model.appearance` here makes the whole window re-render the
    /// moment the theme changes, and feeds the palette to every child view.
    /// `model.systemIsDark` is read too, so "System" tracks macOS live.
    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 224)
            Divider()
            VStack(spacing: 0) {
                header
                Divider()
                filters
                if !model.selectedTags.isEmpty || model.minRating > 0 { activeTagChipsRow }
                selectionBar
                assetBrowser
                footer
            }
            .frame(maxWidth: .infinity)
            if model.showInspector {
                Divider().transition(.opacity)
                InspectorView(model: model).frame(width: 282)
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.showInspector)
        .background(palette.canvas)
        .foregroundStyle(palette.ink)
        .tint(palette.accent)
        .environment(\.palette, palette)
        .preferredColorScheme(model.effectiveColorScheme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: palette)
        .quickLookPreview($model.previewURL)
        .overlay { floatingOverlays }
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12), value: model.previewImageAsset?.id)
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12), value: model.previewAnimatedAsset?.id)
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.12), value: model.previewVideoAsset?.id)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast, palette: palette) { model.toast = nil }
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: model.toast?.id)
        .alert("Something needs your attention", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
        )) { Button("OK") { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
        .alert("Rename folder", isPresented: Binding(
            get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } }
        )) {
            TextField("Folder name", text: $folderName)
            Button("Rename") {
                if let folder = renamingFolder { Task { await model.renameFolder(folder, to: folderName) } }
                renamingFolder = nil
            }
            Button("Cancel", role: .cancel) { renamingFolder = nil }
        }
        .alert("Delete folder?", isPresented: Binding(
            get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let folder = deletingFolder { Task { await model.deleteFolder(folder) } }
                deletingFolder = nil
            }
            Button("Cancel", role: .cancel) { deletingFolder = nil }
        } message: {
            let count = deletingFolder.map { folder in
                model.assets.filter { $0.folderIDs.contains(folder.id) }.count
            } ?? 0
            Text("“\(deletingFolder?.name ?? "")” will be removed. \(count > 0 ? "\(count) \(count == 1 ? "asset keeps its files" : "assets keep their files") and simply leaves this folder." : "No assets are inside it.")")
        }
        .alert("Permanently delete?", isPresented: Binding(
            get: { purgeRequest != nil }, set: { if !$0 { purgeRequest = nil } }
        )) {
            Button("Delete", role: .destructive) {
                switch purgeRequest {
                case .emptyTrash: model.emptyTrash()
                case .selection: model.deletePermanently(ids: Array(model.selectedIDs))
                case nil: break
                }
                purgeRequest = nil
            }
            Button("Cancel", role: .cancel) { purgeRequest = nil }
        } message: {
            let ids: [UUID] = {
                switch purgeRequest {
                case .emptyTrash: return model.assets.filter(\.isTrashed).map(\.id)
                case .selection: return Array(model.selectedIDs)
                case nil: return []
                }
            }()
            let referenced = model.assets.filter { ids.contains($0.id) && $0.originalPath != nil }.count
            let managed = ids.count - referenced
            Text("\(ids.count) \(ids.count == 1 ? "entry" : "entries") will be removed from the library, along with their thumbnails. "
                + (referenced > 0 ? "\(referenced) referenced \(referenced == 1 ? "file stays" : "files stay") untouched on disk. " : "")
                + (managed > 0 ? "\(managed) library \(managed == 1 ? "copy moves" : "copies move") to the Finder Trash, so a mistake is recoverable there. " : ""))
        }
        .sheet(item: $newMoodboardRequest) { request in
            MoodboardCreationView(model: model, request: request)
        }
        .sheet(isPresented: $model.presentStudio) { StudioView(model: model) }
        .sheet(isPresented: $presentSaveSmart) { saveSmartFolderSheet }
        .sheet(isPresented: $presentBatchRename) { batchRenameSheet }
        .sheet(isPresented: $model.presentNewFolder) {
            VStack(alignment: .leading, spacing: 20) {
                Label("New folder", systemImage: "folder.badge.plus").font(.title2.weight(.medium))
                Text("A home for a project, a style, or a passing obsession.").foregroundStyle(.secondary)
                TextField("Folder name", text: $folderName).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
                    .onSubmit { createFolder() }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.presentNewFolder = false }
                    Button("Create folder") { createFolder() }.buttonStyle(.borderedProminent)
                        .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(28).frame(width: 420)
        }
        .sheet(isPresented: $model.presentAutomationSettings) { AutomationSettingsView(model: model) }
        .sheet(isPresented: $model.presentWatchedFolders) { WatchedFoldersView(model: model) }
        .background {
            Button("Search") { searchFocused = true }.keyboardShortcut("f", modifiers: .command).hidden()
        }
        .onChange(of: model.scope) { _, _ in gridFocused = true; browserAnchor = nil }
        .onChange(of: model.browserAssets.map(\.id)) { _, ids in
            let displayed = Set(ids)
            cardGeometry.frames = cardGeometry.frames.filter { displayed.contains($0.key) }
        }
        .onChange(of: model.query) { _, _ in model.selectedIDs = [] }
        .onChange(of: model.kind) { _, _ in model.selectedIDs = [] }
    }

    @ViewBuilder
    private var sidebarSections: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            sidebarLibrary
            sidebarWatchedFolders
            sidebarCategories
            sidebarFolders
            sidebarSmartFolders
            sidebarTags
        }
        .padding(.horizontal, 12)
        .animation(SidebarFold.motion(reduceMotion: reduceMotion), value: categoriesExpanded)
        .animation(SidebarFold.motion(reduceMotion: reduceMotion), value: foldersExpanded)
        .animation(SidebarFold.motion(reduceMotion: reduceMotion), value: tagsExpanded)
    }

    @ViewBuilder
    private var sidebarLibrary: some View {
        EyebrowLabel("LIBRARY").padding(.horizontal, 14).padding(.bottom, 9)
        navigationRow("All assets", symbol: "square.grid.2x2", scope: .all)
        navigationRow("Favorites", symbol: "heart", scope: .favorites)
        navigationRow("Recently added", symbol: "clock", scope: .recent)
        navigationRow("Untagged", symbol: "tag.slash", scope: .untagged)
    }

    @ViewBuilder private var sidebarWatchedFolders: some View {
        HStack {
            EyebrowLabel("WATCHED FOLDERS")
            Spacer()
            Button { model.presentWatchedFolders = true } label: { Image(systemName: "folder.badge.gearshape") }
                .buttonStyle(PressScale()).accessibilityLabel("Manage watched folders")
        }.padding(.horizontal, 14).padding(.top, 24).padding(.bottom, 8)
        if model.watchedFolders.isEmpty {
            Button { model.presentWatchedFolders = true } label: {
                Label("Connect folders…", systemImage: "plus").font(.panelBody)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.buttonStyle(PressScale()).accessibilityLabel("Connect watched folders")
        } else {
            ForEach(model.watchedFolders) { folder in
                navigationRow(folder.name, symbol: folder.isPaused ? "pause.circle" : folder.isUnavailable ? "externaldrive.badge.exclamationmark" : "folder.badge.arrow.trianglehead.2.clockwise",
                    scope: .watched(folder.id))
                    .contextMenu {
                        Button("Manage watched folders…") { model.presentWatchedFolders = true }
                        Button("Scan now") { Task { await model.scanWatchedFolders(folderID: folder.id) } }
                            .disabled(model.isScanningFolders || folder.isPaused)
                        Button(folder.isPaused ? "Resume watching" : "Pause watching") { Task { await model.pauseWatchedFolder(folder) } }
                            .disabled(model.isScanningFolders)
                    }
            }
        }
    }

    @ViewBuilder
    private var sidebarCategories: some View {
        HStack {
            SidebarSectionHeader(title: "CATEGORIES", expanded: $categoriesExpanded)
            Spacer()
            Button { model.presentAutomationSettings = true } label: { Image(systemName: "gearshape").font(.system(size: 12)) }
                .buttonStyle(PressScale()).accessibilityLabel("Settings: categories, AI, and appearance").disabled(model.isOrganizing)
        }.padding(.horizontal, 14).padding(.top, 29).padding(.bottom, 8)
        FoldingSection(expanded: categoriesExpanded, motion: SidebarFold.motion(reduceMotion: reduceMotion)) {
            ForEach(model.categories, id: \.self) { category in
                if model.count(for: .category(category)) > 0 {
                    let file = { ids in model.assignCategory(category, to: ids) }
                    navigationRow(category, symbol: "square.stack", scope: .category(category),
                        drop: AssetDropDelegate(
                            onAssets: file,
                            onImportURLs: { urls in model.assignCategory(category, to: model.assetIDs(forURLs: urls)) },
                            acceptsImport: false),
                        file: file)
                }
            }
            if model.activeAssets.isEmpty {
                Text("Sorted as you collect").font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 5)
            }
        }
    }

    @ViewBuilder
    private var sidebarFolders: some View {
        HStack {
            SidebarSectionHeader(title: "FOLDERS", expanded: $foldersExpanded)
            Spacer()
            Button { folderName = ""; model.presentNewFolder = true } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .medium))
            }.buttonStyle(PressScale()).help("New folder · ⇧⌘N").accessibilityLabel("New folder")
        }.padding(.horizontal, 14).padding(.top, 29).padding(.bottom, 8)
        FoldingSection(expanded: foldersExpanded, motion: SidebarFold.motion(reduceMotion: reduceMotion)) {
            if model.folders.isEmpty {
                Button { model.presentNewFolder = true } label: {
                    Label("Create your first folder", systemImage: "folder.badge.plus")
                        .font(.system(size: 11)).foregroundStyle(palette.secondary)
                }.buttonStyle(PressScale()).padding(.horizontal, 14).padding(.vertical, 8)
            }
            ForEach(model.folders) { folder in
                folderRow(folder)
            }
        }
    }

    private func folderRow(_ folder: AssetFolder) -> some View {
        let file = { ids in model.fileAssets(ids, into: folder.id) }
        return navigationRow(folder.name, symbol: "folder", scope: .folder(folder.id),
            drop: AssetDropDelegate(
                onAssets: file,
                onImportURLs: { urls in
                    let ids = model.assetIDs(forURLs: urls)
                    if ids.isEmpty { Task { await model.importURLs(urls, into: folder.id) } }
                    else { model.fileAssets(ids, into: folder.id) }
                },
                acceptsImport: !model.isImporting),
            file: file)
            .contextMenu {
                moodboardMenu(model.assets.filter { !$0.isTrashed && $0.isVisualImage && $0.folderIDs.contains(folder.id) }.map(\.id), name: folder.name)
                Divider()
                Button { renamingFolder = folder; folderName = folder.name } label: {
                    Label("Rename…", systemImage: "pencil")
                }
                Button(role: .destructive) { deletingFolder = folder } label: {
                    Label("Delete Folder…", systemImage: "folder.badge.minus")
                }
            }
    }

    @ViewBuilder
    private var sidebarTags: some View {
        let tags = model.tags
        if !tags.isEmpty {
            HStack {
                SidebarSectionHeader(title: "TAGS", expanded: $tagsExpanded)
                Spacer()
                if model.selectedTags.count > 1 {
                    Picker("", selection: $model.tagMatchAll) {
                        Text("All").tag(true)
                        Text("Any").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .frame(width: 78)
                    .help(model.tagMatchAll
                        ? "Showing assets that carry EVERY selected tag"
                        : "Showing assets that carry ANY selected tag")
                }
            }.padding(.horizontal, 14).padding(.top, 29).padding(.bottom, 8)
            // Keep rows directly in the sidebar's lazy stack. A measured
            // folding VStack eagerly creates thousands of offscreen rows,
            // including when collapsed.
            if tagsExpanded {
                ForEach(tags, id: \.self) { tag in
                    tagRow(tag)
                }
            }
        }
    }

    private func tagRow(_ tag: String) -> some View {
        TagRow(label: tag, model: model, drop: AssetDropDelegate(
            onAssets: { ids in model.tagAssets(ids, with: tag) },
            onImportURLs: { urls in model.tagAssets(model.assetIDs(forURLs: urls), with: tag) },
            acceptsImport: false),
            file: { ids in model.tagAssets(ids, with: tag) }, drag: cardDrag)
    }

    @ViewBuilder
    private var sidebarSmartFolders: some View {
        if !model.smartFolders.isEmpty {
            HStack {
                EyebrowLabel("SMART FOLDERS")
                Spacer()
            }.padding(.horizontal, 14).padding(.top, 29).padding(.bottom, 8)
            ForEach(model.smartFolders) { folder in
                smartFolderRow(folder)
            }
        }
    }

    private func smartFolderRow(_ folder: SmartFolder) -> some View {
        Button { model.applySmartFolder(folder) } label: {
            HStack(spacing: 11) {
                Image(systemName: "sparkle.magnifyingglass").font(.system(size: 13)).frame(width: 17)
                Text(folder.name).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                Text(model.count(forSmart: folder).formatted()).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 10)
                .background(palette.selected.opacity(0.18), in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Apply saved search: \(folder.name)")
        .contextMenu {
            Button(role: .destructive) { model.deleteSmartFolder(folder) } label: {
                Label("Delete Smart Folder…", systemImage: "trash")
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(nsImage: Bundle.main.url(forResource: "AtelierTitleIcon", withExtension: "png")
                    .flatMap(NSImage.init(contentsOf:)) ?? NSImage())
                    .resizable().interpolation(.high).frame(width: 46, height: 46)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Atelier").font(.system(size: 24, weight: .medium, design: .serif)).tracking(-0.8)
                    Text("A place for ideas").font(.system(size: 11)).foregroundStyle(palette.secondary)
                }
            }
            .padding(.horizontal, 23).padding(.top, 48).padding(.bottom, 35)

            ScrollView {
                sidebarSections
            }.scrollIndicators(.hidden)
            navigationRow("Trash", symbol: "trash", scope: .trash).padding(.horizontal, 12).padding(.bottom, 14)
            Rectangle().fill(palette.line).frame(height: 1)
            Button { NSWorkspace.shared.open(model.repository.root) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "internaldrive").font(.system(size: 16))
                    VStack(alignment: .leading, spacing: 3) {
                        EyebrowLabel("ON THIS MAC")
                        Text("\(model.assets.count) assets · \(ByteCountFormatter.string(fromByteCount: model.assets.reduce(0) { $0 + $1.byteCount }, countStyle: .file))")
                            .font(.system(size: 10)).foregroundStyle(palette.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 10))
                }.padding(22)
            }.buttonStyle(PressScale()).help("Open library in Finder")
        }.background(palette.sidebar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 23) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.stack").font(.system(size: 10))
                        EyebrowLabel("PERSONAL LIBRARY")
                    }.foregroundStyle(palette.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(model.title).font(.system(size: 31, weight: .regular, design: .serif)).tracking(-0.7)
                        Text(model.visibleAssets.count.formatted()).font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(palette.secondary)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                            .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: model.visibleAssets.count)
                        if case .tag(let tag) = model.scope {
                            Button { model.navigate(.all) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "tag.fill").font(.system(size: 8))
                                    Text(tag).lineLimit(1)
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 11))
                                }
                                .font(.system(size: 11)).padding(.horizontal, 9).padding(.vertical, 4)
                                .background(palette.accent.opacity(0.22), in: Capsule())
                                .overlay(Capsule().stroke(palette.accent.opacity(0.55)))
                            }
                            .buttonStyle(PressScale()).foregroundStyle(palette.ink)
                            .help("Clear this tag filter")
                            .accessibilityLabel("Clear tag filter \(tag)")
                        }
                    }
                }
                Spacer()
                HStack(spacing: 6) {
                    if model.organizeState != .idle { StatusIndicator(state: model.organizeState) }
                    Menu {
                        Button("Organize Selected Assets") { model.organize(ids: Array(model.selectedIDs)) }
                            .disabled(model.selectedIDs.isEmpty || model.scope == .trash)
                        Button("Organize Unprocessed Assets (\(model.unorganizedIDs.count))") { model.organize(ids: model.unorganizedIDs) }
                            .disabled(model.unorganizedIDs.isEmpty)
                        Button("Reanalyze Visible Assets (\(model.visibleAssets.count))") { model.organize(ids: model.visibleAssets.map(\.id)) }
                            .disabled(model.visibleAssets.isEmpty || model.scope == .trash)
                        if model.organizeState == .failure, let retry = model.retryOrganize {
                            Button("Retry failed organization", action: retry)
                        }
                        Divider()
                        Button("Organization Settings…") { model.presentAutomationSettings = true }.disabled(model.isOrganizing)
                        if model.isOrganizing {
                            Divider()
                            Button("Stop Organization") { model.cancelOrganization() }
                        }
                    } label: {
                        Text(model.isOrganizing ? "Organizing…" : model.organizeState == .success ? "Organized" : model.organizeState == .failure ? "Organization failed" : "Organize")
                            .font(.system(size: 11, weight: .medium))
                    }.menuStyle(.borderlessButton).fixedSize()
                }.padding(.trailing, 12)
                Button {
                    if model.importState == .failure, let retry = model.retryImport { retry() }
                    else { model.chooseImport() }
                } label: {
                    OperationButtonLabel(title: model.isImporting ? "Importing…" : model.importState == .failure ? "Retry import…" : "Import assets", symbol: "plus", state: model.importState).font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 15).padding(.vertical, 10)
                }.buttonStyle(PressScale()).foregroundStyle(palette.canvas).background(palette.accent, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                    .disabled(model.isImporting).help("Import files or folders · ⌘I")
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                TextField("Search assets, labels, and descriptions…", text: $model.query)
                    .textFieldStyle(.plain).font(.system(size: 12)).focused($searchFocused)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary) }
                        .buttonStyle(PressScale()).accessibilityLabel("Clear search")
                } else {
                    Text("⌘ F").font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line, lineWidth: 1))
        }
        .padding(.horizontal, 28).padding(.top, 46).padding(.bottom, 23)
    }


    private var filters: some View {
        GeometryReader { geometry in
            filterControls(compact: geometry.size.width < 700)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }.frame(height: 58).padding(.horizontal, 25)
    }

    private func filterControls(compact: Bool) -> some View {
        HStack(spacing: 4) {
            filterChipsContainer
            if model.displayMode == .grid && !compact { densityControl }
            displayModeControl
            CompactSelect(title: "Sort assets", selection: $model.sort, options: AssetSort.allCases, searchable: false) { $0.rawValue }
                .frame(width: compact ? 112 : 128)
            CompactSelect(title: "Rating filter", selection: $model.minRating, options: Array(0...5),
                          searchable: false, symbol: model.minRating > 0 ? "star.fill" : "star") { stars in
                stars == 0 ? "Any rating" : String(repeating: "★", count: stars) + String(repeating: "☆", count: 5 - stars) + " and up"
            }
            .fixedSize()
            .help("Filter by minimum rating · rate selected assets with keys 1–5, 0 clears")
            Button { model.showInspector.toggle() } label: {
                Image(systemName: "sidebar.right").font(.system(size: 14))
            }.buttonStyle(PressScale()).padding(.leading, 10).help("Toggle inspector · ⌥⌘I").accessibilityLabel("Toggle inspector")
        }
    }

    /// A–Z rail for name-sorted libraries big enough to want one: jump to the
    /// first asset of each letter present. Hidden below ~40 assets.
    private var indexLetters: [(letter: String, id: UUID)] {
        guard model.sort == .name, model.visibleAssets.count > 40 else { return [] }
        var seen = Set<String>()
        var result: [(letter: String, id: UUID)] = []
        for asset in model.visibleAssets {
            let letter = String(asset.name.prefix(1)).uppercased()
            if seen.insert(letter).inserted { result.append((letter, asset.id)) }
        }
        return result
    }

    @ViewBuilder
    private func indexScrubber() -> some View {
        let letters = indexLetters
        if !letters.isEmpty {
            VStack(spacing: 1) {
                ForEach(letters, id: \.letter) { entry in
                    Button(entry.letter) {
                        withAnimation { scrollPosition.scrollTo(id: entry.id, anchor: .top) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondary)
                    .frame(width: 16, height: 11).contentShape(Rectangle())
                    .help("Jump to \(entry.letter)")
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 3)
            .background(palette.elevated.opacity(0.9), in: RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous).stroke(palette.line))
            .padding(.trailing, 8)
        }
    }


    private var marqueeOverlay: some View {
        MarqueeOverlayRect(marquee: marquee, accent: palette.accent)
    }

    /// Cards under the current rubber band, from the cached card frames —
    /// one dictionary pass per drag update, no per-card work.
    private var marqueeTick: Set<UUID> {
        guard let rect = marquee.normalizedRect else { return [] }
        return GridGeometry.selection(in: rect, frames: cardGeometry.frames)
    }

    /// The live selection: cards under the band, plus cards that scrolled
    /// out of the viewport while the band was over them (auto-scroll
    /// survivors). Shrinking the band over visible cards drops them — the
    /// band's coverage is the selection whenever the content isn't actively
    /// scrolling. ⌘-additive drags also keep the pre-existing selection.
    /// During the drag only the overlay hears about it — the model is
    /// published exactly once, on release.
    private func applyMarqueeSelection(final: Bool) {
        let scrolled = marquee.scrollOffset != marquee.lastOffset
        marquee.lastOffset = marquee.scrollOffset
        if !scrolled, marquee.viewportHeight > 0, let rect = marquee.normalizedRect {
            marquee.accumulated = marquee.accumulated.filter { id in
                guard let frame = cardGeometry.frames[id] else { return false }
                return rect.intersects(frame)
                    || frame.maxY <= 0            // scrolled off above
                    || frame.minY >= marquee.viewportHeight  // scrolled off below
            }
        }
        marquee.accumulated.formUnion(marqueeTick)
        // Recompute every tick: during auto-scroll the accumulated set can
        // stay the same while the cards physically slide, and cached viewport
        // rectangles would otherwise detach from their cards.
        marquee.highlightedFrames = marquee.accumulated.compactMap { cardGeometry.frames[$0] }
        guard final else { return }
        var selection = marquee.accumulated
        if marquee.additive { selection.formUnion(model.selectedIDs) }
        if selection != model.selectedIDs { model.selectedIDs = selection }
    }

    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                marquee.pointerViewportY = value.location.y
                // A card drag owns the pointer; the marquee must not arm
                // alongside it (frame motion mid-drag can fool the
                // empty-space check otherwise).
                guard cardDrag.carry == nil else { return }
                if marquee.start == nil {
                    // Only begin on empty space: a start inside any card
                    // belongs to that card's own drag (filing, export).
                    guard GridGeometry.startsOnEmptySpace(value.startLocation, frames: cardGeometry.frames) else { return }
                    marquee.start = value.startLocation
                    marquee.additive = NSEvent.modifierFlags.contains(.command)
                    marquee.accumulated = []
                    if !marquee.additive { model.selectedIDs = [] }
                }
                guard marquee.start != nil else { return }
                marquee.current = value.location
                applyMarqueeSelection(final: false)
                updateMarqueeAutoscroll()
            }
            .onEnded { value in
                guard marquee.start != nil else { return }
                marquee.current = value.location
                applyMarqueeSelection(final: true)
                autoscrollTask?.cancel()
                autoscrollTask = nil
                marquee.start = nil
                marquee.current = .zero
                marquee.additive = false
                marquee.accumulated = []
                marquee.highlightedFrames = []
            }
    }

    /// Dragging into the top/bottom edge band scrolls the grid under the
    /// marquee; cards passing through the band accumulate into the selection.
    /// Speed ramps with how deep the pointer sits in the band.
    private func updateMarqueeAutoscroll() {
        let edge: CGFloat = 56
        guard marquee.start != nil, marquee.viewportHeight > 0 else { return }
        let y = marquee.pointerViewportY
        guard y < edge || y > marquee.viewportHeight - edge else { return }
        guard autoscrollTask == nil else { return }
        autoscrollTask = Task { @MainActor in
            var target = marquee.scrollOffset
            while !Task.isCancelled, marquee.start != nil {
                let y = marquee.pointerViewportY
                let direction: CGFloat = y > marquee.viewportHeight - edge ? 1 : (y < edge ? -1 : 0)
                guard direction != 0 else { break }
                // Depth INTO the edge band: 0 at the band's inner boundary,
                // 1 at the viewport edge — and clamped there when the pointer
                // pushes past it. Speed ramps up the harder you push; the
                // old formula measured distance-from-the-edge instead, so
                // the scroll slowed down the deeper you went.
                let penetration: CGFloat = direction > 0
                    ? max(0, min(1, (y - (marquee.viewportHeight - edge)) / edge))
                    : max(0, min(1, (edge - y) / edge))
                let step = direction * (6 + 40 * penetration)
                target += step
                scrollPosition.scrollTo(point: CGPoint(x: 0, y: target))
                applyMarqueeSelection(final: false)
                try? await Task.sleep(for: .milliseconds(8))
            }
            autoscrollTask = nil
        }
    }

    private var assetBrowser: some View {
        ZStack {
            if model.isLoading { ProgressView("Opening library…") }
            else if model.visibleAssets.isEmpty { emptyState }
            else if model.displayMode == .grid { gridScroll }
            else { assetListScroll }
            if isDropTarget {
                dropVeil
            }
        }
        // One destination negotiates every supported representation. Nested URL
        // targets claimed browser drags but decoded them into empty arrays.
        .dropDestination(for: ImportedDrop.self) { items, _ in
            guard !AssetDragging.isInternalDrag else { return false }
            guard !items.isEmpty, !model.isImporting else { return false }
            let captured = BrowserDragSource.capture()
            let sources = browserDragSource?.changeCount == captured.changeCount ? browserDragSource!.sources : captured.sources
            model.importDroppedItems(items, dragSources: sources)
            return true
        } isTargeted: { targeted in
            isDropTarget = targeted && !AssetDragging.isInternalDrag
            if isDropTarget { browserDragSource = BrowserDragSource.capture() }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: model.scope)
    }

    private var dropVeil: some View {
        RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous).fill(palette.selected.opacity(0.96))
            .overlay {
                VStack(spacing: 14) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 36, weight: .light))
                    Text("Drop to collect").font(.system(size: 27, design: .serif))
                    Text("Your originals stay right where they are.").font(.system(size: 12))
                }.foregroundStyle(palette.accent)
            }.padding(18).allowsHitTesting(false)
    }

    private var gridScroll: some View {
        let assets = model.browserAssets
        return ScrollView {
                    AssetGrid(minimumCardWidth: model.thumbnailSize, retainsCards: model.sort == .custom) {
                        ForEach(Array(assets.enumerated()), id: \.element.id) { index, asset in
                            AssetCard(asset: asset, repository: model.repository, selected: model.selectedIDs.contains(asset.id), thumbnailRevision: model.thumbnailRevision, query: model.query,
                                analysisState: model.analysisState(for: asset),
                                stackCount: model.stackCount(for: asset),
                                marqueeActive: marquee.start != nil,
                                onCardFrame: { frame in
                                    guard cardGeometry.frames[asset.id] != frame else { return }
                                    cardGeometry.frames[asset.id] = frame
                                },
                                zoomNamespace: previewZoom,
                                zoomed: model.previewImageAsset?.id == asset.id || model.previewVideoAsset?.id == asset.id || model.previewAnimatedAsset?.id == asset.id)
                                .equatable()
                                .contentShape(Rectangle())
                                .contextMenu {
                                    Button { model.preview(asset) } label: { Label("Quick Look", systemImage: "eye") }
                                    Button { model.organize(ids: model.selectedIDs.contains(asset.id) ? Array(model.selectedIDs) : [asset.id]) } label: { Label("Generate labels & description", systemImage: "sparkles") }
                                        .disabled(asset.isTrashed)
                                    Button { model.mutate(asset.id) { $0.isFavorite.toggle() } } label: {
                                        Label(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                                            systemImage: asset.isFavorite ? "heart.slash" : "heart")
                                    }
                                    stackActions(asset)
                                    cardMoodboardMenu(asset)
                                    Divider()
                                    Button { model.export(asset) } label: { Label("Export Original…", systemImage: "square.and.arrow.up") }
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([model.repository.fileURL(for: asset)])
                                    } label: { Label("Reveal in Finder", systemImage: "folder") }
                                        .help("Show the original file in Finder")
                                    Divider()
                                    Button(role: .destructive) {
                                        model.selectedIDs = [asset.id]
                                        model.trashSelected()
                                    } label: { Label("Move to Trash", systemImage: "trash") }
                                        .disabled(asset.isTrashed)
                                }
                                .modifier(ImmediateClick(select: { model.select(asset); gridFocused = true }, doubleClick: {
                                    model.selectedIDs = [asset.id]
                                    withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18)) { model.preview(asset) }
                                }))
                                .modifier(AssetDragSystem(model: model, drag: cardDrag, asset: asset,
                                    index: index, frames: cardGeometry.binding))
                                // Insertion/removal animation for imports and
                                // trash — but identity during a drag commit,
                                // so the reorder's structural diff can never
                                // fade moved neighbours out and back in.
                                .transition(cardDrag.committing ? .identity : .asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                                .opacity(model.draggingIDs.contains(asset.id) ? 0 : 1)
                                // Nil during a drag commit: a value-scoped animation armed in
                                // the same update as the reorder animates POSITION changes too —
                                // the dropped card slid from its old slot and neighbours blinked.
                                // The float crossfades over the restore, so the snap is invisible.
                                .animation(cardDrag.committing ? nil : .easeOut(duration: 0.18), value: model.draggingIDs)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(asset.name), \(asset.kind.label)\(model.selectedIDs.contains(asset.id) ? ", selected" : "")")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { model.select(asset); gridFocused = true }
                                .accessibilityAction(named: "Preview") { model.preview(asset) }
                        }
                    }
                    .padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 28)
                    .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.1), value: model.visibleAssets.count)
                }
                .focusable().focused($gridFocused).focusEffectDisabled()
                .onCommand(#selector(NSResponder.selectAll(_:))) { model.selectAllVisibleAssets() }
                .onKeyPress(.space) { closePreviewOrPreview(); return .handled }
                .onKeyPress(.return) { closePreviewOrPreview(); return .handled }
                .onKeyPress(.escape) { handleBrowserEscape(); return .handled }
                .onKeyPress(.rightArrow) { moveSelection(1); return .handled }
                .onKeyPress(.leftArrow) { moveSelection(-1); return .handled }
                .onKeyPress(.downArrow) { moveSelectionVertical(down: true); return .handled }
                .onKeyPress(.upArrow) { moveSelectionVertical(down: false); return .handled }
                .onKeyPress(KeyEquivalent("1")) { model.rateSelected(1); return .handled }
                .onKeyPress(KeyEquivalent("2")) { model.rateSelected(2); return .handled }
                .onKeyPress(KeyEquivalent("3")) { model.rateSelected(3); return .handled }
                .onKeyPress(KeyEquivalent("4")) { model.rateSelected(4); return .handled }
                .onKeyPress(KeyEquivalent("5")) { model.rateSelected(5); return .handled }
                .onKeyPress(KeyEquivalent("0")) { model.rateSelected(0); return .handled }
                .coordinateSpace(name: "gridArea")
                .modifier(AssetGridScrollActivity())
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { cardDrag.gridGlobalOrigin = $0 }
                .overlay(alignment: .trailing) { indexScrubber() }
                .overlay(alignment: .topLeading) { marqueeOverlay }
                // The marquee rect is pinned to content coordinates, so while
                // auto-scrolling its top edge legitimately moves above the
                // viewport — clip it to the grid area instead of letting it
                // render over the toolbar.
                .clipped()
                // After the clip: the float positions in gridArea space
                // (the known-good math) but renders beyond the grid, over
                // the sidebar, while a filing drag crosses it.
                .overlay { CardDragFloat(model: model, drag: cardDrag) }
                .modifier(CardDragScrolling(drag: cardDrag, position: $scrollPosition))
                .task(id: model.displayMode) { await restoreBrowserPosition() }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y
                } action: { _, new in
                    if marquee.scrollOffset != new { marquee.scrollOffset = new }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.containerSize.height
                } action: { _, new in
                    marquee.viewportHeight = new
                }
                .simultaneousGesture(marqueeGesture)
                // Clicking empty grid space (cards claim their own taps)
                // dismisses the selection.
                .onTapGesture { if !model.selectedIDs.isEmpty { model.selectedIDs = [] } }
        .id(model.scope)
        .transition(.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)

    }

    private var assetListScroll: some View {
        let assets = model.browserAssets
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("NAME").frame(maxWidth: .infinity, alignment: .leading)
                Text("CATEGORY").frame(width: 150, alignment: .leading)
                Text("TYPE").frame(width: 86, alignment: .leading)
                Text("SIZE").frame(width: 85, alignment: .trailing)
                Text("ADDED").frame(width: 95, alignment: .trailing)
            }
            .font(.panelEyebrow)
            .tracking(1)
            .foregroundStyle(palette.secondary)
            .padding(.horizontal, 22).frame(height: 32)
            Rectangle().fill(palette.line).frame(height: 1)
            ScrollView {
                AssetList(retainsRows: model.sort == .custom) {
                    ForEach(Array(assets.enumerated()), id: \.element.id) { index, asset in
                        AssetListRow(asset: asset, repository: model.repository,
                            selected: model.selectedIDs.contains(asset.id),
                            thumbnailRevision: model.thumbnailRevision,
                            analysisState: model.analysisState(for: asset),
                            zoomNamespace: previewZoom,
                            zoomed: model.previewImageAsset?.id == asset.id || model.previewAnimatedAsset?.id == asset.id || model.previewVideoAsset?.id == asset.id)
                        .contentShape(Rectangle())
                        .modifier(ImmediateClick(select: { model.select(asset); gridFocused = true }, doubleClick: {
                            model.selectedIDs = [asset.id]
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18)) { model.preview(asset) }
                        }))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gridArea")) } action: { frame in
                            if cardGeometry.frames[asset.id] != frame { cardGeometry.frames[asset.id] = frame }
                        }
                        .modifier(AssetDragSystem(model: model, drag: cardDrag, asset: asset,
                            index: index, frames: cardGeometry.binding))
                        .contextMenu { assetMenu(asset) }
                        .opacity(model.draggingIDs.contains(asset.id) ? 0 : 1)
                        // Nil during a drag commit: a value-scoped animation armed in
                        // the same update as the reorder animates POSITION changes too —
                        // the dropped card slid from its old slot and neighbours blinked.
                        // The float crossfades over the restore, so the snap is invisible.
                        .animation(cardDrag.committing ? nil : .easeOut(duration: 0.18), value: model.draggingIDs)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(asset.name), \(asset.kind.label)\(model.selectedIDs.contains(asset.id) ? ", selected" : "")")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { model.select(asset); gridFocused = true }
                        .accessibilityAction(named: "Preview") { model.preview(asset) }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .focusable().focused($gridFocused).focusEffectDisabled()
            .onCommand(#selector(NSResponder.selectAll(_:))) { model.selectAllVisibleAssets() }
            .onKeyPress(.space) { closePreviewOrPreview(); return .handled }
            .onKeyPress(.return) { closePreviewOrPreview(); return .handled }
            .onKeyPress(.escape) { handleBrowserEscape(); return .handled }
            .onKeyPress(.rightArrow) { moveSelection(1); return .handled }
            .onKeyPress(.leftArrow) { moveSelection(-1); return .handled }
            .onKeyPress(.downArrow) { moveSelection(1); return .handled }
            .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
            .onKeyPress(KeyEquivalent("1")) { model.rateSelected(1); return .handled }
            .onKeyPress(KeyEquivalent("2")) { model.rateSelected(2); return .handled }
            .onKeyPress(KeyEquivalent("3")) { model.rateSelected(3); return .handled }
            .onKeyPress(KeyEquivalent("4")) { model.rateSelected(4); return .handled }
            .onKeyPress(KeyEquivalent("5")) { model.rateSelected(5); return .handled }
            .onKeyPress(KeyEquivalent("0")) { model.rateSelected(0); return .handled }
            .coordinateSpace(name: "gridArea")
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { cardDrag.gridGlobalOrigin = $0 }
            .clipped()
            .overlay { CardDragFloat(model: model, drag: cardDrag, listNamespace: previewZoom) }
            .modifier(CardDragScrolling(drag: cardDrag, position: $scrollPosition))
                .task(id: model.displayMode) { await restoreBrowserPosition() }
            .onTapGesture { if !model.selectedIDs.isEmpty { model.selectedIDs = [] } }
        }
        .id(model.scope)
        .frame(maxWidth: .infinity, maxHeight: .infinity)

    }

    /// Active combination filters — shown only while a multi-tag selection
    /// or rating floor is set, because that state is otherwise invisible.
    private var activeTagChipsRow: some View {
        HStack(spacing: 6) {
            ForEach(model.selectedTags.sorted(), id: \.self) { tag in
                filterTagChip(tag)
            }
            if model.selectedTags.count > 1 {
                Text(model.tagMatchAll ? "match all" : "match any")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
            }
            if model.minRating > 0 {
                HStack(spacing: 4) {
                    Text(String(repeating: "★", count: model.minRating)).foregroundStyle(palette.accent)
                    Button { model.minRating = 0 } label: {
                        Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                    }.buttonStyle(PressScale()).foregroundStyle(palette.secondary)
                        .frame(width: 14, height: 14).contentShape(Rectangle())
                        .accessibilityLabel("Clear rating filter")
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(palette.selected.opacity(0.6), in: Capsule())
            }
            Spacer(minLength: 0)
            Button("Save as smart folder") { saveSmartFolderName = ""; presentSaveSmart = true }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
                .buttonStyle(PressScale())
                .help("Save the current filters as a sidebar smart folder")
        }
        .padding(.horizontal, 25).padding(.top, 6).padding(.bottom, 1)
    }

    private var saveSmartFolderSheet: some View {
        VStack(spacing: 14) {
            Text("Save Smart Folder").font(.system(size: 16, weight: .medium))
            TextField("Name", text: $saveSmartFolderName).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
            Text("Snapshots the current search, tags, type, color, and rating filters into the sidebar.")
                .font(.system(size: 10)).foregroundStyle(palette.secondary)
            HStack {
                Button("Cancel", role: .cancel) { presentSaveSmart = false }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let name = saveSmartFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { model.createSmartFolder(named: name) }
                    presentSaveSmart = false
                }.keyboardShortcut(.defaultAction).disabled(saveSmartFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 360)
    }

    private var batchRenameSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Batch Rename").font(.system(size: 16, weight: .medium))
            TextField("Pattern", text: $renamePattern).textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
            HStack(spacing: 6) {
                ForEach(LibraryModel.renameTokens, id: \.0) { token, description in
                    Button(token) { renamePattern += token }
                        .buttonStyle(.borderless).font(.system(size: 10, design: .monospaced))
                        .help(description)
                }
            }
            renamePreview
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { presentBatchRename = false }.keyboardShortcut(.cancelAction)
                Button("Rename \(model.selectedIDs.count)") {
                    model.renameAssets(Array(model.selectedIDs), pattern: renamePattern)
                    presentBatchRename = false
                }.keyboardShortcut(.defaultAction).disabled(model.selectedIDs.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }

    @ViewBuilder private var renamePreview: some View {
        if let first = model.visibleAssets.first(where: { model.selectedIDs.contains($0.id) }) {
            let preview = model.renderedRename(renamePattern, for: first, index: 0)
            VStack(alignment: .leading, spacing: 4) {
                Text("Preview").font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
                Text(first.name).font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.secondary)
                Text("→  \(preview.isEmpty ? "(empty)" : preview)").font(.system(size: 11, design: .monospaced))
            }
        }
    }

    private func filterTagChip(_ tag: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "number").font(.system(size: 10))
            Text(tag).font(.system(size: 10)).lineLimit(1)
            Button { model.toggleTag(tag) } label: {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(PressScale()).foregroundStyle(palette.secondary)
            .frame(width: 14, height: 14).contentShape(Rectangle())
            .accessibilityLabel("Remove tag \(tag) from filter")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(palette.selected.opacity(0.6), in: Capsule())
        .foregroundStyle(palette.ink)
    }

    private var selectionBar: some View {
        GeometryReader { geometry in
            selectionControls(compact: geometry.size.width < 700)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: 40).padding(.horizontal, 28)
        .background(palette.sidebar.opacity(0.55))
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
    }

    @State private var studioMenuPresented = false

    private enum StudioAction: String, CaseIterable {
        case compare = "Compare selected images…", cull = "Cull this collection…", boards = "Moodboards…", duplicates = "Review similar images…"
        case all = "Show all", keep = "Kept", reject = "Rejected", unreviewed = "Unreviewed"
        case stack = "Stack selected assets"
    }

    private var studioMenu: some View {
        Button { studioMenuPresented.toggle() } label: {
            HStack(spacing: 5) {
                Text("Studio")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
        }
        .buttonStyle(PressScale()).fixedSize()
        .popover(isPresented: $studioMenuPresented, arrowEdge: .bottom) {
            SelectOptions<StudioAction>(title: "Studio", selection: selectedStudioReview,
                options: StudioAction.allCases, searchable: false,
                enabled: studioActionEnabled, section: studioActionSection,
                label: { $0.rawValue }, choose: performStudioAction)

        }
    }

    private func studioActionEnabled(_ action: StudioAction) -> Bool {
        action != .stack || model.selectedIDs.count >= 2
    }

    private func studioActionSection(_ action: StudioAction) -> String? {
        switch action {
        case .all: "Review decisions"
        case .stack: "Stacks"
        default: nil
        }
    }

    private func performStudioAction(_ action: StudioAction) {
        studioMenuPresented = false
        switch action {
        case .compare: model.openStudio(.compare)
        case .cull: model.openStudio(.cull)
        case .boards: model.openStudio(.boards)
        case .duplicates: model.openStudio(.duplicates)
        case .all: model.reviewFilter = nil
        case .keep: model.reviewFilter = "keep"
        case .reject: model.reviewFilter = "reject"
        case .unreviewed: model.reviewFilter = "unreviewed"
        case .stack: model.stackSelection()
        }
    }

    private var selectedStudioReview: StudioAction {
        switch model.reviewFilter {
        case "keep": .keep
        case "reject": .reject
        case "unreviewed": .unreviewed
        default: .all
        }
    }

    private func selectionControls(compact: Bool) -> some View {
        HStack(spacing: compact ? 12 : 14) {
            if compact {
                Menu("Select") { selectionCommands }
                    .menuStyle(.borderlessButton).fixedSize()
            } else {
                selectionCommands
            }
            studioMenu
            Spacer(minLength: 4)
            Text("\(model.selectedIDs.count.formatted()) selected" + (model.reviewFilter.map { " · \($0)" } ?? ""))
                .font(.panelCount).foregroundStyle(palette.secondary).lineLimit(1).fixedSize()
            if model.scope != .trash, !model.selectedIDs.isEmpty {
                Button { renamePattern = "{name}"; presentBatchRename = true } label: {
                    if compact { Image(systemName: "pencil") }
                    else { Label("Rename…", systemImage: "pencil") }
                }.help("Batch rename the selected assets").accessibilityLabel("Rename…")
            }
            if model.scope == .trash {
                if compact {
                    Menu("Trash") { trashCommands }.menuStyle(.borderlessButton).fixedSize()
                } else { trashCommands }
            } else {
                Button(role: .destructive) { model.trashSelected() } label: {
                    if compact { Image(systemName: "trash") }
                    else { Label("Move selected to Trash", systemImage: "trash") }
                }
                .disabled(model.selectedIDs.isEmpty)
                .help("Move selected assets to recoverable Trash · ⌘Delete")
                .accessibilityLabel("Move selected to Trash")
            }
        }
        .buttonStyle(.borderless).font(.system(size: 11))
    }

    @ViewBuilder private var selectionCommands: some View {
        Button("Select all") { model.selectAllVisibleAssets(); gridFocused = true }
            .disabled(model.visibleAssets.isEmpty).help("Select every asset in this view · ⌘A")
        Button("Select all images") { model.selectAllVisibleImages(); gridFocused = true }
            .disabled(!model.visibleAssets.contains { $0.isVisualImage })
        if !model.selectedIDs.isEmpty {
            Button("Deselect") { model.deselectAll() }.foregroundStyle(palette.secondary)
        }
    }

    @ViewBuilder private var trashCommands: some View {
        Button { model.restoreSelected() } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
            .disabled(model.selectedIDs.isEmpty)
        Button(role: .destructive) { purgeRequest = .selection } label: { Label("Delete Permanently", systemImage: "trash.slash") }
            .disabled(model.selectedIDs.isEmpty)
        Button(role: .destructive) { purgeRequest = .emptyTrash } label: { Label("Empty Trash", systemImage: "trash.fill") }
            .disabled(model.count(for: .trash) == 0)
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line, lineWidth: 1).frame(width: 66, height: 80).rotationEffect(.degrees(-12)).offset(x: -15, y: 3)
                RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).fill(palette.canvas).frame(width: 66, height: 80)
                    .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line, lineWidth: 1)).rotationEffect(.degrees(10)).offset(x: 12)
                Image(systemName: model.scope == .trash ? "trash" : "photo.on.rectangle.angled")
                    .font(.system(size: 27, weight: .ultraLight)).foregroundStyle(palette.accent)
            }.frame(height: 100)
            Text(emptyTitle).font(.system(size: 29, weight: .regular, design: .serif)).tracking(-0.6)
            Text(emptyDescription).font(.system(size: 12)).foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center).lineSpacing(5).frame(maxWidth: 320)
            if model.scope == .all && model.query.isEmpty && model.kind == nil && !model.colorFilterActive {
                Button("Choose files to import") { model.chooseImport() }
                    .buttonStyle(.bordered).controlSize(.large).padding(.top, 6).disabled(model.isImporting)
                Text("Or drop files and folders anywhere here").font(.system(size: 10)).foregroundStyle(palette.secondary)
            } else if !model.query.isEmpty || model.kind != nil || model.colorFilterActive {
                Button("Clear filters") { clearAllFilters() }.buttonStyle(.bordered)
            }
        }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        if !model.query.isEmpty || model.kind != nil || model.colorFilterActive { return "Nothing here just yet." }
        switch model.scope {
        case .all: return "A home for your next idea."
        case .favorites: return "Keep the good ones close."
        case .trash: return "Nothing left behind."
        case .untagged: return "Everything has a label."
        default: return "Room for inspiration."
        }
    }

    private var emptyDescription: String {
        if !model.query.isEmpty || model.kind != nil || model.colorFilterActive { return "Try a different search or clear your filters." }
        switch model.scope {
        case .all: return "Collect images, films, type, and little sparks of inspiration. Make them easy to find again."
        case .favorites: return "Tap the heart on an asset to keep it in this collection."
        case .trash: return "Assets you remove appear here. You can restore them whenever you need."
        case .untagged: return "New assets without tags will appear here."
        case .watched: return "New files from this folder appear automatically. Open Watched Folders to check its scan status."
        default: return "Import files or add assets to this collection from the inspector."
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if model.isImporting { ProgressView(value: model.importProgress).progressViewStyle(.linear).tint(palette.accent) }
            else if model.isOrganizing { ProgressView(value: model.organizingProgress).progressViewStyle(.linear).tint(palette.accent) }
            Rectangle().fill(palette.line).frame(height: 1)
            HStack(spacing: 8) {
                StatusIndicator(state: model.feedbackState)
                Text(model.isImporting ? model.status : model.isOrganizing ? model.organizingStatus : !model.operationMessage.isEmpty ? model.operationMessage : model.selectedIDs.isEmpty ? model.status : "\(model.selectedIDs.count) selected · Space to preview")
                    .font(.system(size: 10)).lineLimit(1).foregroundStyle(palette.secondary)
                if model.feedbackState == .failure, let retry = model.retryOperation {
                    Button("Retry", action: retry).buttonStyle(PressScale()).font(.panelBody).foregroundStyle(palette.accent)
                }
                Spacer(minLength: 12)
                if model.isOrganizing {
                    Button { model.cancelOrganization() } label: { Image(systemName: "stop.circle").font(.system(size: 13)) }
                        .buttonStyle(PressScale()).help("Stop organization").accessibilityLabel("Stop organization")
                }
                if model.displayMode == .grid {
                    Image(systemName: "square.grid.3x3").font(.system(size: 10)).foregroundStyle(palette.secondary)
                    Slider(value: $model.thumbnailSize, in: 130...280).frame(width: 80).controlSize(.mini)
                        .accessibilityLabel("Thumbnail size")
                }
            }.padding(.horizontal, 26).frame(height: 43)
        }
    }

    private func navigationRow(_ label: String, symbol: String, scope: LibraryScope, drop: AssetDropDelegate? = nil, file: (([UUID]) -> Void)? = nil) -> some View {
        NavigationRow(label: label, symbol: symbol, scope: scope, model: model, drop: drop, file: file, drag: cardDrag)
    }

    @ViewBuilder
    private var floatingOverlays: some View {
        if model.presentTour {
            TourView(palette: palette) {
                UserDefaults.standard.set(true, forKey: "Atelier.tourCompleted")
                model.presentTour = false
            }
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.presentTour)
        } else if model.presentCommandPalette {
            commandPaletteOverlay
        } else if let asset = model.previewImageAsset {
            let position = imagePreviewPosition(for: asset)
            floatingPreview(asset.id, style: .bare) {
                ImageViewerView(url: model.repository.fileURL(for: asset),
                    thumbnailURL: model.repository.thumbnailURL(for: asset), title: asset.name,
                    position: position.position, total: position.total,
                    onClose: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewImageAsset = nil } })
                    .onDrag { AssetDragging.provider(ids: [asset.id], fileURL: model.repository.fileURL(for: asset)) }
                    .id(asset.id)
            } dismiss: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewImageAsset = nil } }
        } else if let asset = model.previewVideoAsset {
            floatingPreview(asset.id) {
                VideoPreviewView(url: model.repository.fileURL(for: asset), title: asset.name,
                    onClose: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewVideoAsset = nil } })
                    .id(asset.id)
            } dismiss: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewVideoAsset = nil } }
        } else if let asset = model.previewAnimatedAsset {
            floatingPreview(asset.id, style: .bare) {
                AnimatedImagePreviewView(url: model.repository.fileURL(for: asset), title: asset.name,
                    onClose: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewAnimatedAsset = nil } })
                    .id(asset.id)
            } dismiss: { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { model.previewAnimatedAsset = nil } }
        }
    }

    private func imagePreviewPosition(for asset: Asset) -> (position: Int, total: Int) {
        let images = model.visibleAssets.filter { $0.isVisualImage }
        return ((images.firstIndex(where: { $0.id == asset.id }) ?? 0) + 1, images.count)
    }

    private var commandPaletteOverlay: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.3)).ignoresSafeArea()
                .onTapGesture { model.presentCommandPalette = false }
            CommandPalette(model: model, palette: palette)
                .padding(.top, 90)
                .transition(.scale(scale: 0.97).combined(with: .opacity))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.presentCommandPalette)
    }

    /// Previews float over the still-visible library instead of a modal
    /// sheet: clicking anywhere outside closes them, and the content still
    /// drags down to dismiss.
    private var anyPreviewOpen: Bool {
        model.previewImageAsset != nil || model.previewVideoAsset != nil || model.previewAnimatedAsset != nil
    }

    private func closeAllPreviews() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            model.previewImageAsset = nil
            model.previewVideoAsset = nil
            model.previewAnimatedAsset = nil
        }
    }

    private func handleBrowserEscape() {
        if anyPreviewOpen || model.toast != nil {
            closeAllPreviews()
            model.toast = nil
        } else { model.selectedIDs = [] }
    }

    /// Space: close an open preview, otherwise open one for the selection.
    private func closePreviewOrPreview() {
        if anyPreviewOpen { closeAllPreviews() } else { model.preview() }
    }

    private func floatingPreview(_ zoomID: UUID, style: PreviewStyle = .card, @ViewBuilder _ content: () -> some View, dismiss: @escaping () -> Void) -> some View {
        ZStack {
            Rectangle().fill(.black.opacity(style == .bare ? 0.8 : 0.45)).ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityLabel("Close preview")
                .transition(.opacity)
            // Matched geometry drives the open/close morph; the explicit
            // scale transition is gone because composing it with the
            // geometry morph collapsed toward the top-leading corner.
            content()
                .modifier(PreviewPanelChrome(style: style, palette: palette))
                .matchedGeometryEffect(id: zoomID, in: previewZoom)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
        }
        .background { PreviewKeyboardMonitor(model: model) }
    }

    private enum Density: CaseIterable {
        case compact, regular, large
        var size: Double { switch self { case .compact: 130; case .regular: 190; case .large: 260 } }
        var symbol: String { switch self { case .compact: "circle.grid.3x3"; case .regular: "square.grid.3x3"; case .large: "square.grid.2x2" } }
        var label: String { switch self { case .compact: "Compact grid"; case .regular: "Regular grid"; case .large: "Large grid" } }
    }

    private var currentDensity: Density {
        Density.allCases.min(by: { abs($0.size - model.thumbnailSize) < abs($1.size - model.thumbnailSize) }) ?? .regular
    }

    /// Three grid densities sharing one tracking pill, like the filter tabs.
    /// Switching animates the card sizes too, so the grid reflows visibly.
    private var densityControl: some View {
        HStack(spacing: 2) {
            ForEach(Density.allCases, id: \.self) { density in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.25)) {
                        model.thumbnailSize = density.size
                    }
                } label: {
                    Image(systemName: density.symbol).font(.system(size: 10))
                        .foregroundStyle(currentDensity == density ? palette.ink : palette.secondary)
                        .frame(width: 26, height: 22)
                        .background {
                            if currentDensity == density {
                                Capsule().fill(palette.selected.opacity(0.7))
                                    .matchedGeometryEffect(id: "densityPill", in: densityPill)
                            }
                        }
                }
                .buttonStyle(PressScale())
                .help(density.label)
                .accessibilityLabel(density.label)
            }
        }
    }

    /// Label of the currently active type filter, used to key the pill frame.
    private var activeFilterKey: String {
        switch model.kind {
        case nil: return "all"
        case .image: return "image"
        case .video: return "video"
        case .audio: return "audio"
        case .font: return "font"
        case .document: return "document"
        }
    }

    private func selectFilter(_ kind: AssetKind?, key: String) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.16)) {
            model.kind = kind
        }
        // The pill is driven by an explicit display-timer spring: SwiftUI's
        // implicit and transactional animation paths all proved skippable
        // under rapid clicking (filmed teleporting with every mechanism).
        pillModel.retarget(filterFrames[key], animated: !reduceMotion)
    }

    private var filterChips: some View {
        let counts = model.kindCounts
        // One persistent capsule behind the chips, positioned from measured
        // chip frames. The former per-chip matchedGeometryEffect handed the
        // capsule off by remove+insert and occasionally missed its animated
        // transaction — the pill teleported instead of gliding.
        return ZStack(alignment: .topLeading) {
            FilterPill(model: pillModel, fill: palette.selected.opacity(0.7))
            HStack(spacing: 4) {
                ColorFilterChip(model: model).padding(.trailing, 4)
                filterButton("All", key: "all", kind: nil, count: counts.values.reduce(0, +))
                ForEach([AssetKind.image, .video, .audio, .font, .document], id: \.self) { kind in
                    filterButton(kind == .image ? "Images" : kind == .audio ? "Audio" : kind.label + "s",
                        key: kind.label.lowercased(), kind: kind, count: counts[kind, default: 0])
                }
            }
        }
        .coordinateSpace(name: "filterRow")
        .background {
            // Ideal-width measurement for the fits-without-scrolling check.
            GeometryReader { proxy in
                Color.clear
                    .onAppear { filterChipsWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { filterChipsWidth = $0 }
            }
        }
    }

    /// The chips scroll only when they overflow the available width. A
    /// ScrollView's pan recognizer cancels Button taps that carry even a
    /// pixel of movement — rapid clicking always drifts, so pills dropped
    /// clicks. When the row fits, it renders as a plain row with no scroll
    /// gesture to steal anything.
    @ViewBuilder
    private var filterChipsContainer: some View {
        GeometryReader { geo in
            Group {
                if filterChipsWidth > 0, filterChipsWidth <= geo.size.width {
                    filterChips
                } else {
                    ScrollView(.horizontal) { filterChips }
                        .scrollIndicators(.hidden)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                        .help("Scroll horizontally for more filters")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 30)
    }

    private func filterButton(_ text: String, key: String, kind: AssetKind?, count: Int) -> some View {
        FilterChip(text: text, key: key, kind: kind, count: count, active: model.kind == kind,
            model: model, palette: palette, reduceMotion: reduceMotion,
            onSelect: { selectFilter(kind, key: key) }) { frame in
                if filterFrames[key] != frame {
                    filterFrames[key] = frame
                    // Keep the pill with its chip when the window resizes.
                    if key == activeFilterKey { pillModel.retarget(frame, animated: false) }
                }
            }
    }

    private func clearAllFilters() {
        model.reviewFilter = nil
        if case .tag = model.scope { model.navigate(.all) }
        model.query = ""
        model.kind = nil
        model.clearColorFilter()
    }

    private func switchDisplayMode(to mode: AssetDisplayMode) {
        guard model.displayMode != mode else { return }
        browserAnchor = BrowserPosition.anchor(order: model.browserAssets.map(\.id), selected: model.selectedIDs,
                                               frames: cardGeometry.frames, height: cardDrag.viewportSize.height)
        model.displayMode = mode
    }

    private func restoreBrowserPosition() async {
        guard let anchor = browserAnchor else { return }
        await Task.yield()
        guard !Task.isCancelled, model.browserAssets.contains(where: { $0.id == anchor }) else { return }
        scrollPosition.scrollTo(id: anchor, anchor: .center)
        browserAnchor = nil
    }

    private var displayModeControl: some View {
        HStack(spacing: 2) {
            ForEach(AssetDisplayMode.allCases, id: \.self) { mode in
                Button {
                    switchDisplayMode(to: mode)
                } label: {
                    Image(systemName: mode == .grid ? "square.grid.2x2" : "list.bullet")
                        .font(.system(size: 11))
                        .foregroundStyle(model.displayMode == mode ? palette.ink : palette.secondary)
                        .frame(width: 26, height: 22)
                        .background {
                            if model.displayMode == mode {
                                Capsule().fill(palette.selected.opacity(0.7))
                                    .matchedGeometryEffect(id: "displayModePill", in: displayModePill)
                            }
                        }
                }
                .buttonStyle(PressScale())
                .help(mode == .grid ? "Grid view" : "List view")
                .accessibilityLabel(mode == .grid ? "Grid view" : "List view")
                .accessibilityAddTraits(model.displayMode == mode ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.displayMode)
    }

    @ViewBuilder private func assetMenu(_ asset: Asset) -> some View {
        Button("Quick Look") { model.preview(asset) }
        stackActions(asset)
        cardMoodboardMenu(asset)
        if !asset.isTrashed { Button("Generate Labels & Description") { model.organize(ids: model.selectedIDs.contains(asset.id) ? Array(model.selectedIDs) : [asset.id]) } }
        Button(asset.isFavorite ? "Remove from Favorites" : "Add to Favorites") { model.mutate(asset.id) { $0.isFavorite.toggle() } }
        Button("Export Original…") { model.export(asset) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.repository.fileURL(for: asset)]) }
        if !model.folders.isEmpty {
            Menu("Add to Folder") {
                ForEach(model.folders) { folder in
                    Button(folder.name) { model.fileAssets([asset.id], into: folder.id) }
                }
            }
        }
        Divider()
        if asset.isTrashed {
            Button("Restore") { model.mutate(asset.id) { $0.isTrashed = false } }
        } else {
            Button("Move to Trash", role: .destructive) { model.trashAssets([asset.id]) }
        }
    }

    private func cardMoodboardMenu(_ asset: Asset) -> some View {
        let ids = model.selectedIDs.contains(asset.id) ? model.selectedIDs : [asset.id]
        return Menu("Add to moodboard") {
            ForEach(model.moodboards) { board in
                Button(board.name) { model.addToMoodboard(model.moodboardImageIDs(for: ids), boardID: board.id) }
            }
            if !model.moodboards.isEmpty { Divider() }
            Button("New moodboard…") {
                newMoodboardRequest = MoodboardCreationRequest(imageIDs: model.moodboardImageIDs(for: ids), name: asset.name)
            }
        }.disabled(model.moodboardEligibleIDs.isDisjoint(with: ids))
    }

    private func moodboardMenu(_ ids: [UUID], name: String) -> some View {
        Menu("Add to moodboard") {
            ForEach(model.moodboards) { board in
                Button(board.name) { model.addToMoodboard(ids, boardID: board.id) }
            }
            if !model.moodboards.isEmpty { Divider() }
            Button("New moodboard…") {
                newMoodboardRequest = MoodboardCreationRequest(imageIDs: ids, name: name)
            }
        }.disabled(ids.isEmpty)
    }

    @ViewBuilder private func stackActions(_ asset: Asset) -> some View {
        if let id = asset.stackID {
            Button(model.expandedStacks.contains(id) ? "Collapse stack" : "Expand stack (\(model.stackCount(for: asset)))") {
                if model.expandedStacks.contains(id) { model.expandedStacks.remove(id) } else { model.expandedStacks.insert(id) }
            }
            Button("Use as stack cover") { model.setStackCover(asset) }
            Button("Dissolve stack") { model.dissolveStack(asset) }
        }
    }

    private func createFolder() {
        let name = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.presentNewFolder = false
        folderName = ""
        Task { await model.createFolder(name) }
    }

    private func moveSelection(_ offset: Int) {
        let assets = model.browserAssets
        guard !assets.isEmpty else { return }
        let current = assets.firstIndex { model.selectedIDs.contains($0.id) } ?? (offset > 0 ? -1 : assets.count)
        model.selectedIDs = [assets[min(assets.count - 1, max(0, current + offset))].id]
    }

    /// Vertical arrow navigation walks the visual grid (same column, next
    /// row) via the cached card frames; at the grid's edge it falls back to
    /// the next asset in list order.
    private func moveSelectionVertical(down: Bool) {
        let assets = model.browserAssets
        guard !assets.isEmpty else { return }
        if let current = assets.first(where: { model.selectedIDs.contains($0.id) }),
           let frame = cardGeometry.frames[current.id],
           let neighbor = GridGeometry.verticalNeighbor(of: frame, frames: cardGeometry.frames, down: down),
           assets.contains(where: { $0.id == neighbor }) {
            model.selectedIDs = [neighbor]
        } else {
            moveSelection(down ? 1 : -1)
        }
    }
}

/// Display-timer spring driving the filter pill. Every intermediate frame
/// is published explicitly — there is no implicit animation machinery left
/// to skip, so the pill cannot teleport (the same pattern that made the
/// marquee overlay reliable).
@MainActor final class FilterPillModel: ObservableObject {
    @Published var frame: CGRect? = nil
    private var target: CGRect? = nil
    private var velocityX = 0.0, velocityY = 0.0, velocityW = 0.0, velocityH = 0.0
    private var timer: Timer?

    func retarget(_ to: CGRect?, animated: Bool) {
        guard to != target || frame == nil else { return }
        target = to
        guard let to else { frame = nil; stop(); return }
        if frame == nil || !animated {
            frame = to
            velocityX = 0; velocityY = 0; velocityW = 0; velocityH = 0
            stop()
            return
        }
        if timer == nil {
            // .common mode is the whole point: while a mouse button is held
            // (event tracking — i.e., every chip press), the runloop leaves
            // default mode and default-mode timers STOP FIRING. The pill
            // froze mid-flight for the length of every click and chased
            // stale targets after release.
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func tick() {
        guard let target, var f = frame else { stop(); return }
        let stiffness = 320.0, damping = 21.0, dt = 1.0 / 120.0
        (f.origin.x, velocityX) = FilterPillModel.spring(f.origin.x, velocityX, target.minX, stiffness, damping, dt)
        (f.origin.y, velocityY) = FilterPillModel.spring(f.origin.y, velocityY, target.minY, stiffness, damping, dt)
        (f.size.width, velocityW) = FilterPillModel.spring(f.size.width, velocityW, target.width, stiffness, damping, dt)
        (f.size.height, velocityH) = FilterPillModel.spring(f.size.height, velocityH, target.height, stiffness, damping, dt)
        frame = f
        let settled = abs(f.minX - target.minX) < 0.3 && abs(f.minY - target.minY) < 0.3
            && abs(f.width - target.width) < 0.3 && abs(f.height - target.height) < 0.3
        if settled { frame = target; stop() }
    }

    /// One semi-implicit Euler step of a damped spring; matches the feel of
    /// SwiftUI's .spring(duration: 0.32, bounce: 0.16) closely enough.
    private static func spring(_ value: CGFloat, _ velocity: Double, _ to: CGFloat, _ k: Double, _ c: Double, _ dt: Double) -> (CGFloat, Double) {
        let force = -k * (Double(value) - Double(to)) - c * velocity
        let next = velocity + force * dt
        return (value + CGFloat(next * dt), next)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// The tracking pill as its own observing view — reading the animator's
/// frame inside LibraryView's body silently updated nothing, because the
/// view never observed the model; the pill only moved whenever some other
/// state happened to re-render the row.
private struct FilterPill: View {
    @ObservedObject var model: FilterPillModel
    let fill: Color

    var body: some View {
        if let frame = model.frame {
            Capsule().fill(fill)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
        }
    }
}

/// A type-filter chip. Deliberately NOT a Button: inside the horizontal
/// ScrollView, Button taps get canceled by the scroll recognizer whenever a
/// click carries a few pixels of drift (rapid clicking always drifts), and
/// layering compensating gestures on the Button still left drops. A single
/// minimumDistance-0 DragGesture claims the pointer sequence immediately —
/// nothing can cancel it — and a release within ~12px of travel selects.
/// Trackpad scrolling is unaffected (scroll events never enter the drag
/// pipeline); click-dragging a chip no longer pans the row, which is fine.
private struct FilterChip: View {
    let text: String
    let key: String
    let kind: AssetKind?
    let count: Int
    let active: Bool
    let model: LibraryModel
    let palette: Palette
    let reduceMotion: Bool
    var onSelect: () -> Void
    var onFrame: (CGRect) -> Void

    @State private var isPressed = false

    var body: some View {
        HStack(spacing: 5) {
            Text(text)
            Text(count.formatted()).font(.panelCount)
                .foregroundStyle(palette.secondary)
        }
        // Uniform weight: a weight change would resize the active chip,
        // reflow every neighbor, re-measure frames, and force the tracking
        // pill through a two-stage animation — the occasionally-skipped
        // glide. Emphasis comes from the ink color and the pill instead.
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(active ? palette.ink : palette.secondary)
        // Generous target: the whole padded rectangle is tappable, a little
        // outside the visible text too.
        .padding(.horizontal, 15).padding(.vertical, 9)
        .contentShape(Rectangle())
        .background((isPressed ? palette.selected.opacity(0.35) : Color.clear), in: Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // Select on PRESS-DOWN (native segmented-control feel).
                    // The old select-on-release added a perceptible delay and,
                    // under rapid clicking, clustered retargets could land
                    // before a glide rendered its first frame — the pill
                    // teleported with the animation machinery working fine.
                    if !isPressed {
                        isPressed = true
                        onSelect()
                    }
                }
                .onEnded { _ in isPressed = false }
        )
        // System-managed pointing hand; the former NSCursor push/pop stack
        // went unbalanced when SwiftUI recreated a chip mid-hover, leaving a
        // stale cursor for ~a second after each filter switch.
        .pointerStyle(.link)
        .help("Filter by \(text)")
        .accessibilityElement()
        .accessibilityLabel("\(text), \(count) assets")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.kind = kind }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("filterRow"))
        } action: { frame in
            onFrame(frame)
        }
    }
}

/// A tag row that toggles membership in the multi-tag filter (click to
/// add/remove; combination semantics live in `tagMatchAll`).
private struct TagRow: View {
    let label: String
    let model: LibraryModel
    var drop: AssetDropDelegate? = nil
    var file: (([UUID]) -> Void)? = nil
    var drag: CardDragModel? = nil
    @Environment(\.palette) private var palette
    @State private var isHovered = false
    @State private var isDropTargeted = false

    private var selected: Bool { model.selectedTags.contains(label) }

    var body: some View {
        Button { model.selectSidebarTag(label, extending: NSEvent.modifierFlags.contains(.shift) || NSApp.currentEvent?.modifierFlags.contains(.shift) == true) } label: {
            HStack(spacing: 11) {
                Image(systemName: selected ? "number.circle.fill" : "number").font(.system(size: 13)).frame(width: 17)
                Text(label).font(.system(size: 12, weight: selected ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                Text(model.count(for: .tag(label)).formatted()).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 10)
                .background(background, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
        .buttonStyle(.plain).help("Select tag: \(label) · Shift-click to add or remove")
        .modifier(NavigationRowDrop(drop: drop, isTargeted: $isDropTargeted))
        .modifier(SidebarDropRegistration(drag: drag, key: "tag:\(label)", action: file))
    }

    private var background: Color {
        if isDropTargeted || drag?.hoveredSidebar == "tag:\(label)" { return palette.accent.opacity(0.35) }
        if selected { return palette.selected.opacity(0.55) }
        if isHovered { return palette.selected.opacity(0.35) }
        return .clear
    }
}

/// Sidebar row with its hover and drop state held locally — the old shared
/// @State re-evaluated the whole window on every sidebar hover.
private struct NavigationRow: View {
    let label: String
    let symbol: String
    let scope: LibraryScope
    let model: LibraryModel
    /// When set, the row accepts internal asset drags (category/tag filing).
    var drop: AssetDropDelegate? = nil
    /// The same filing action, reachable from the gesture drag.
    var file: (([UUID]) -> Void)? = nil
    var drag: CardDragModel? = nil
    @Environment(\.palette) private var palette
    @State private var isHovered = false
    @State private var isDropTargeted = false

    private var background: Color {
        if isDropTargeted || drag?.hoveredSidebar == scope.sidebarKey { return palette.accent.opacity(0.35) }
        if model.scope == scope { return palette.selected }
        if isHovered { return palette.selected.opacity(0.35) }
        return .clear
    }

    var body: some View {
        Button { model.navigate(scope) } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: 13, weight: .regular)).frame(width: 17)
                Text(label).font(.system(size: 12, weight: model.scope == scope ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 4)
                Text(model.count(for: scope).formatted()).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(palette.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 10)
                .background(background, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
        .buttonStyle(.plain).help(label)
        .modifier(NavigationRowDrop(drop: drop, isTargeted: $isDropTargeted))
        .modifier(SidebarDropRegistration(drag: drag, key: scope.sidebarKey, action: file))
    }
}

extension LibraryScope {
    /// Stable identity for gesture-drag filing registration.
    var sidebarKey: String {
        switch self {
        case .all: "scope:all"
        case .favorites: "scope:favorites"
        case .recent: "scope:recent"
        case .untagged: "scope:untagged"
        case .trash: "scope:trash"
        case .folder(let id): "folder:\(id.uuidString)"
        case .watched(let id): "watched:\(id.uuidString)"
        case .tag(let tag): "tag:\(tag)"
        case .category(let category): "category:\(category)"
        }
    }
}

/// Registers a sidebar row as a gesture-drag filing target: its global
/// frame updates on layout, and the drag resolves drops against it.
struct SidebarDropRegistration: ViewModifier {
    let drag: CardDragModel?
    let key: String
    let action: (([UUID]) -> Void)?
    @Environment(\.sidebarSectionExpanded) private var expanded
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { newFrame in
                frame = newFrame
                registerFrame()
            }
            .onChange(of: expanded) { _, _ in registerFrame() }
            // Lazy rows can reappear with unchanged geometry and retained
            // state, so a geometry-change callback alone will not re-register.
            .onAppear { registerFrame() }
            .onDisappear { drag?.sidebarTargets[key] = nil }
    }

    private func registerFrame() {
        guard let drag else { return }
        if expanded, let action, !frame.isEmpty { drag.sidebarTargets[key] = (frame, action) }
        else { drag.sidebarTargets[key] = nil }
    }
}

/// Attaches the drop target only when a handler exists, keeping the
/// no-drop rows untouched.
private struct NavigationRowDrop: ViewModifier {
    let drop: AssetDropDelegate?
    @Binding var isTargeted: Bool

    func body(content: Content) -> some View {
        if let drop {
            content.onDrop(of: Self.types(for: drop), delegate: Self.targeted(drop, isTargeted: $isTargeted))
        } else {
            content
        }
    }

    private static func targeted(_ drop: AssetDropDelegate, isTargeted: Binding<Bool>) -> AssetDropDelegate {
        var copy = drop
        copy.onTargeted = { isTargeted.wrappedValue = $0 }
        return copy
    }

    private static func types(for drop: AssetDropDelegate) -> [UTType] {
        drop.acceptsImport ? [.atelierAssets, .fileURL] : [.atelierAssets]
    }
}

/// Marquee drag state kept in its own object so per-tick rect updates
/// re-render only the overlay. Driving these through LibraryView @State
/// re-evaluated the entire window — sidebar, toolbar, every card — on each
/// mouse move, which made the rubber band lag the cursor.
final class MarqueeGestureState: ObservableObject {
    // Rect corners in VIEWPORT coordinates. The selection itself accumulates
    // (see `accumulated`), so cards that scroll past under the band during
    // auto-scroll stay selected without any viewport↔content coordinate
    // conversion — that conversion silently desynced and broke selection.
    @Published var start: CGPoint?
    @Published var current: CGPoint = .zero
    // Live-highlight outlines for the accumulated selection, drawn by the
    // overlay so the drag never republishes the model (that re-rendered the
    // window on every crossing and made the band hitch).
    @Published var highlightedFrames: [CGRect] = []
    var additive = false
    var pointerViewportY: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var scrollOffset: CGFloat = 0
    var lastOffset: CGFloat = 0
    var accumulated: Set<UUID> = []

    var normalizedRect: CGRect? {
        guard let start else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(current.x - start.x), height: abs(current.y - start.y))
    }
}

/// The only view that observes the live marquee: the rubber band plus the
/// outline of every card the drag has covered. Drawing the outlines here —
/// instead of highlighting cards through the model — keeps the whole drag at
/// overlay cost; the real card borders take over on mouse-up.
private struct MarqueeOverlayRect: View {
    @ObservedObject var marquee: MarqueeGestureState
    let accent: Color

    var body: some View {
        ZStack {
            ForEach(marquee.highlightedFrames.indices, id: \.self) { index in
                let frame = marquee.highlightedFrames[index]
                RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous)
                    .strokeBorder(accent.opacity(0.75), lineWidth: 1.5)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
            if let rect = marquee.normalizedRect {
                Rectangle()
                    .fill(accent.opacity(0.10))
                    .overlay(Rectangle().stroke(accent.opacity(0.45), lineWidth: 1))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Equatable so a marquee publish re-renders only the cards whose inputs
/// actually changed — a sweep crossing one card otherwise re-evaluated every
/// visible card's body (thumbnails included) on each selection publish.
/// The `onCardFrame` closure is excluded from the comparison; it is stable
/// per card position and captures no state the body reads.
struct AssetCard: View, Equatable {
    nonisolated static func == (lhs: AssetCard, rhs: AssetCard) -> Bool {
        lhs.asset == rhs.asset
            && lhs.repository === rhs.repository
            && lhs.selected == rhs.selected
            && lhs.thumbnailRevision == rhs.thumbnailRevision
            && lhs.query == rhs.query
            && lhs.analysisState == rhs.analysisState
            && lhs.stackCount == rhs.stackCount
            && lhs.marqueeActive == rhs.marqueeActive
            && lhs.zoomNamespace == rhs.zoomNamespace
            && lhs.zoomed == rhs.zoomed
    }

    let asset: Asset
    let repository: LibraryRepository
    let selected: Bool
    let thumbnailRevision: Int
    var query = ""
    var analysisState: AssetAnalysisState = .idle
    var stackCount = 0
    var marqueeActive = false
    var onCardFrame: ((CGRect) -> Void)? = nil
    var zoomNamespace: Namespace.ID? = nil
    var zoomed = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomTrailing) {
                ThumbnailView(asset: asset, repository: repository, revision: thumbnailRevision)
                    .frame(maxWidth: .infinity).frame(height: 170)
                    .background(palette.sidebar)
                    .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                    .modifier(ZoomMatch(namespace: zoomNamespace, id: asset.id, active: zoomed))
                if !asset.isVisualImage {
                    Image(systemName: asset.kind.symbol).font(.system(size: 11))
                        .padding(7).background(.regularMaterial, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)).padding(8)
                }
                if stackCount > 1 {
                    Label("\(stackCount)", systemImage: "square.stack.fill")
                        .font(.system(size: 10)).padding(6).background(.regularMaterial, in: Capsule())
                        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if asset.sourceMissing == true {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .padding(7).background(palette.canvas, in: Capsule()).padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityLabel("Source file missing")
                }
                if asset.rating > 0 {
                    Text(String(repeating: "★", count: asset.rating))
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.accent)
                        .padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)).padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                if analysisState != .idle {
                    AssetAnalysisBadge(state: analysisState)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(8)
                }
                Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(palette.accent)
                    .symbolEffect(.bounce, value: asset.isFavorite)
                    .padding(6).background(palette.canvas, in: Circle()).padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    // Fade the whole badge (disc included) — the disc used to
                    // keep rendering as an empty circle on unfavorited cards.
                    .opacity(asset.isFavorite ? 1 : 0)
            }
            HStack(spacing: 6) {
                Text(highlightedName(asset.name)).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Text(asset.fileExtension).font(.panelCount).foregroundStyle(palette.secondary)
            }
            HStack(spacing: 5) {
                Text(asset.category.flatMap { $0 == "Uncategorized" ? nil : $0 } ?? asset.width.flatMap { width in asset.height.map { "\(width) × \($0)" } } ?? asset.kind.label)
                Text("·")
                Text(asset.sizeLabel)
                Spacer(minLength: 0)
            }.font(.panelFootnote).foregroundStyle(palette.secondary).lineLimit(1)
        }
        .padding(7)
        .background(selected ? palette.selected.opacity(0.5) : isHovered ? palette.selected.opacity(0.5) : .clear, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous).stroke(selected ? palette.accent.opacity(0.75) : palette.line, lineWidth: selected ? 1.5 : 1))
        .animation(reduceMotion || marqueeActive ? nil : .spring(duration: 0.15, bounce: 0), value: selected)
        .animation(reduceMotion ? nil : (isHovered ? .easeOut(duration: 0.16) : .easeOut(duration: 0.1)), value: isHovered)
        .onHover { isHovered = $0 }
        // Frame reported to the marquee cache, in viewport coordinates
        // (same space as the rubber band); fires on layout changes only.
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("gridArea"))
        } action: { frame in
            onCardFrame?(frame)
        }
    }

    /// Search matches highlighted in the accent color, per word, so the grid
    /// shows why an asset surfaced.
    private func highlightedName(_ name: String) -> AttributedString {
        var text = AttributedString(name)
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return text }
        for word in words {
            var searchRange = text.startIndex..<text.endIndex
            while let range = text[searchRange].range(of: String(word), options: [.caseInsensitive, .diacriticInsensitive]) {
                text[range].foregroundColor = palette.accent
                text[range].font = .system(size: 11, weight: .semibold)
                searchRange = range.upperBound..<text.endIndex
            }
        }
        return text
    }
}

struct AssetListRow: View {
    let asset: Asset
    let repository: LibraryRepository
    let selected: Bool
    let thumbnailRevision: Int
    let analysisState: AssetAnalysisState
    let zoomNamespace: Namespace.ID
    let zoomed: Bool
    @Environment(\.palette) private var palette
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(asset: asset, repository: repository, revision: thumbnailRevision)
                .frame(width: 48, height: 48)
                .background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .modifier(ZoomMatch(namespace: zoomNamespace, id: asset.id, active: zoomed))
            VStack(alignment: .leading, spacing: 4) {
                Text(asset.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(asset.originalName).font(.system(size: 10)).foregroundStyle(palette.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if analysisState != .idle {
                AssetAnalysisBadge(state: analysisState)
            }
            Text(asset.category ?? "—")
                .frame(width: 150, alignment: .leading)
            Label(asset.fileExtension, systemImage: asset.kind.symbol)
                .frame(width: 86, alignment: .leading)
            Text(asset.sizeLabel).frame(width: 85, alignment: .trailing)
            Text(asset.added.formatted(date: .abbreviated, time: .omitted))
                .frame(width: 95, alignment: .trailing)
        }
        .font(.system(size: 10))
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 6).frame(height: 64)
        .background(selected ? palette.selected.opacity(0.65) : isHovered ? palette.selected.opacity(0.3) : .clear,
            in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line.opacity(0.7)).frame(height: 1) }
        .onHover { isHovered = $0 }
    }
}

private struct AssetAnalysisBadge: View {
    let state: AssetAnalysisState
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 5) {
            StatusIndicator(state: state == .processing || state == .queued ? .working : state == .failed ? .failure : .success)
            Text(label).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(state == .failed ? .orange : state == .succeeded ? palette.accent : palette.ink)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(palette.elevated.opacity(0.94), in: Capsule())
        .overlay(Capsule().stroke(palette.line))
        .allowsHitTesting(false)
        .accessibilityLabel(label == "Done" ? "Analysis complete" : label == "Needs attention" ? "Analysis failed" : "Analysis \(label.lowercased())")
    }

    private var label: String {
        switch state {
        case .idle: ""
        case .queued: "Queued"
        case .processing: "Analyzing"
        case .succeeded: "Done"
        case .failed: "Needs attention"
        }
    }
}

struct ThumbnailView: View {
    let asset: Asset
    let repository: LibraryRepository
    let revision: Int
    @State private var image: NSImage?
    @State private var lastHoverPoint: CGPoint?
    @State private var playbackDelay: Task<Void, Never>?
    @State private var isHoveringVideo = false
    @State private var isVideoPlaying = false
    // Eagle-style scrubbing: hovering a (non-WebM) video thumbnail seeks by
    // mouse position instead of autoplaying. The player lives here so it
    // survives the whole hover session; the fraction is @State so each move
    // re-seeks the representable.
    @State private var videoScrubPlayer: AVQueuePlayer?
    @State private var videoScrubFraction: CGFloat = 0
    // Scrubbing pauses; settling the pointer for ~0.5s resumes playback from
    // the scrubbed position (moving again pauses and scrubs).
    @State private var isScrubPlaying = false
    @State private var isGIFPlaying = false
    @State private var pointerInside = false
    @Environment(\.assetGridIsScrolling) private var isScrolling
    @Environment(\.palette) private var palette

    init(asset: Asset, repository: LibraryRepository, revision: Int) {
        self.asset = asset
        self.repository = repository
        self.revision = revision
        // Synchronous memory hit: a re-created cell renders its thumbnail
        // on the first frame instead of flashing empty.
        _image = State(initialValue: ThumbnailLoader.shared.cachedImage(asset: asset, repository: repository, revision: revision))
    }

    private var canPlayVideoOnHover: Bool {
        asset.kind == .video && ["MP4", "MOV", "M4V", "WEBM"].contains(asset.fileExtension)
    }

    /// After the pointer settles for half a second, playback resumes from
    /// the scrubbed position; any movement cancels it back to scrubbing.
    private func scheduleScrubPlay() {
        playbackDelay?.cancel()
        playbackDelay = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, isHoveringVideo, videoScrubPlayer != nil else { return }
            isScrubPlaying = true
        }
    }

    /// Creates the scrub player paused at the start of its timeline.
    private func beginVideoScrub(url: URL) {
        isVideoPlaying = false
        isScrubPlaying = false
        playbackDelay?.cancel()
        playbackDelay = nil
        let player = AVQueuePlayer()
        player.isMuted = true
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        videoScrubFraction = 0
        videoScrubPlayer = player
    }

    private func scheduleVideoPlayback() {
        playbackDelay?.cancel()
        guard canPlayVideoOnHover else { return }
        playbackDelay = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, isHoveringVideo else { return }
            if asset.fileExtension == "WEBM" { isVideoPlaying = true }
            else {
                beginVideoScrub(url: repository.fileURL(for: asset))
                isScrubPlaying = true
            }
        }
    }

    private func startHover() {
        guard !isScrolling else { return }
        if asset.fileExtension == "GIF" {
            playbackDelay?.cancel()
            playbackDelay = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled, !isScrolling else { return }
                isGIFPlaying = true
            }
        } else if asset.kind == .video {
            isHoveringVideo = true
            if playbackDelay == nil && videoScrubPlayer == nil && !isVideoPlaying {
                scheduleVideoPlayback()
            }
        }
    }

    private func stopHover() {
        playbackDelay?.cancel()
        playbackDelay = nil
        lastHoverPoint = nil
        isHoveringVideo = false
        isVideoPlaying = false
        isScrubPlaying = false
        videoScrubPlayer = nil
        isGIFPlaying = false
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: asset.kind.symbol).font(.system(size: 34, weight: .ultraLight))
                        Text(asset.fileExtension).font(.system(size: 10, design: .monospaced)).tracking(2)
                    }.foregroundStyle(palette.secondary)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
                if let scrubPlayer = videoScrubPlayer {
                    ScrubVideoView(player: scrubPlayer, fraction: videoScrubFraction, playing: isScrubPlaying)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .allowsHitTesting(false)
                } else if isVideoPlaying {
                    Group {
                        if asset.fileExtension == "WEBM" { HoverWebMView(url: repository.fileURL(for: asset)) }
                        else { HoverVideoView(url: repository.fileURL(for: asset)) }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .allowsHitTesting(false)
                }
                if isGIFPlaying {
                    HoverGIFView(url: repository.fileURL(for: asset))
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .allowsHitTesting(false)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    if !isScrolling, asset.kind == .video, geometry.size.width > 0 {
                        let moved = lastHoverPoint.map { hypot($0.x - location.x, $0.y - location.y) > 1.5 } ?? true
                        lastHoverPoint = location
                        if moved {
                            isScrubPlaying = false
                            videoScrubFraction = min(1, max(0, location.x / geometry.size.width))
                            if videoScrubPlayer != nil { scheduleScrubPlay() }
                        }
                    }
                case .ended:
                    stopHover()
                }
            }
        }
        .onHover { hovering in
            pointerInside = hovering
            if hovering { startHover() } else { stopHover() }
        }
        .onChange(of: isScrolling) { _, scrolling in
            if scrolling { stopHover() }
            else if pointerInside { startHover() }
        }
        .onDisappear { stopHover() }
        .task(id: "\(asset.id)-\(revision)") {
            let loaded = await ThumbnailLoader.shared.image(asset: asset, repository: repository, revision: revision)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}
