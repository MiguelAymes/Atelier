import SwiftUI
import AppKit
import AtelierCore

/// Desktop adaptations of SwiftPieces' Step Tray, Choice Group, Status Morph,
/// Commit Button and Confirm Sheet patterns. The surfaces use Atelier's
/// existing palette, and every control is wired to the library model.
struct WatchedFoldersView: View {
    @Bindable var model: LibraryModel
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var disconnecting: WatchedFolder?
    @State private var editing: WatchedFolder?
    @State private var trashEntries = false
    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !embedded {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Watched folders").font(.system(size: 28, design: .serif))
                        Text("New files appear automatically. Your originals stay in place.")
                            .font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Divider()
            }
            if model.watchedFolders.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "folder.badge.plus").font(.system(size: 36, weight: .light)).foregroundStyle(palette.accent)
                    Text(embedded ? "No watched folders" : "Keep inspiration connected.")
                        .font(.system(size: 22, design: .serif))
                    if !embedded {
                        Text("Choose one folder or several. Atelier catches new files while it’s open,\nand checks for changes when you return.")
                            .multilineTextAlignment(.center).font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                    connectButton
                }.frame(maxWidth: .infinity, minHeight: 220)
            } else if embedded {
                HStack {
                    Text("Connected folders").font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    connectButton
                }
                folderList
            } else {
                ScrollView { folderList }.frame(minHeight: 180, maxHeight: 360)
            }
            if let error = model.watchedFolderError {
                Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Button { Task { await model.scanWatchedFolders() } } label: {
                    OperationButtonLabel(title: model.isScanningFolders ? "Indexing…" : "Scan now", symbol: "arrow.clockwise",
                                         state: model.isScanningFolders ? .working : .idle)
                }.disabled(model.isScanningFolders || model.watchedFolders.allSatisfy(\.isPaused))
                Spacer()
                if !embedded && !model.watchedFolders.isEmpty { connectButton }
            }
            Text("Checks every few seconds while Atelier is open. Paused and unavailable folders keep their existing entries and annotations.")
                .font(.panelFootnote).foregroundStyle(palette.secondary)
        }
        .padding(embedded ? 0 : 28)
        .frame(width: embedded ? nil : 720)
        .background(palette.canvas).foregroundStyle(palette.ink).tint(palette.accent)
        .buttonStyle(WatchButtonStyle())
        .preferredColorScheme(model.effectiveColorScheme)
        .environment(\.palette, palette)
        .sheet(isPresented: $adding) { WatchedFolderSetupView(model: model) }
        .sheet(item: $editing) { folder in WatchedFolderOptionsView(model: model, folder: folder) }
        .sheet(item: $disconnecting) { folder in
            VStack(alignment: .leading, spacing: 18) {
                Text("Disconnect “\(folder.name)”?").font(.system(size: 23, design: .serif))
                Text("Atelier will stop watching this folder. Its original files will stay exactly where they are.")
                    .font(.system(size: 12))
                WatchChoiceRow(title: "Move exclusive watched entries to Atelier Trash", detail: "Only entries created by watching this folder and not shared with another watched folder. Manual imports stay in your library.", selected: $trashEntries)
                Text(trashEntries ? "These entries can be restored from Atelier Trash." : "Existing entries, tags, and notes will stay in Atelier.")
                    .font(.panelBody).foregroundStyle(palette.secondary)
                HStack {
                    Button("Cancel") { disconnecting = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Disconnect") {
                        Task { await model.disconnectWatchedFolder(folder, trashEntries: trashEntries); disconnecting = nil }
                    }.buttonStyle(WatchButtonStyle(primary: true)).disabled(model.isScanningFolders)
                }
            }.padding(28).frame(width: 490).background(palette.canvas).environment(\.palette, palette)
                .foregroundStyle(palette.ink).buttonStyle(WatchButtonStyle())
                .preferredColorScheme(model.effectiveColorScheme)
        }
    }

    private var connectButton: some View {
        Button("Connect folders…") { adding = true }
            .buttonStyle(WatchButtonStyle(primary: true))
            .disabled(model.isScanningFolders)
            .accessibilityIdentifier("watch.connect")
    }

    private var folderList: some View {
        LazyVStack(spacing: 12) {
            ForEach(model.watchedFolders) { folder in folderRow(folder) }
        }
    }

    private func folderRow(_ folder: WatchedFolder) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "folder").font(.system(size: 22, weight: .light)).foregroundStyle(palette.accent).padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) {
                    Text(folder.name).font(.system(size: 14, weight: .medium))
                    Text(folder.path).font(.panelBody).foregroundStyle(palette.secondary).textSelection(.enabled).lineLimit(2)
                }
                Spacer()
                Menu {
                    Button("Folder options…") { model.watchedFolderError = nil; editing = folder }
                    Button("Scan now") { Task { await model.scanWatchedFolders(folderID: folder.id) } }.disabled(folder.isPaused)
                    Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path) }
                    Button("Reconnect folder…") { Task { await model.reconnectWatchedFolder(folder) } }
                    Divider()
                    Button("Disconnect…") { trashEntries = false; disconnecting = folder }
                } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }
                    .menuStyle(.borderlessButton).fixedSize().disabled(model.isScanningFolders)
                    .accessibilityLabel("Actions for \(folder.name)")
            }
            HStack(spacing: 8) {
                StatusIndicator(state: statusState(folder))
                Text(statusText(folder)).font(.panelBody)
                Spacer()
                Text("\(folder.assetCount) available").font(.panelCount).foregroundStyle(palette.secondary)
            }
            if let progress = model.watchedProgress[folder.id], progress.totalFiles > 0 {
                WatchProgressView(progress: progress)
            } else if isScanning(folder) {
                ProgressView().progressViewStyle(.linear).tint(palette.accent)
                    .accessibilityLabel("Discovering files in \(folder.name)")
            }
            HStack {
                Button("Show assets") {
                    model.navigate(.watched(folder.id))
                    dismiss()
                }
                .accessibilityLabel("Show assets in \(folder.name)")
                Spacer()
                Button {
                    Task { await model.pauseWatchedFolder(folder) }
                } label: {
                    Label(model.folderPauseRequests[folder.id].map { $0 ? "Pausing…" : "Resuming…" } ?? (folder.isPaused ? "Resume" : "Pause"),
                          systemImage: folder.isPaused ? "play" : "pause")
                }.disabled(model.folderPauseRequests[folder.id] != nil)
                    .accessibilityLabel("\(folder.isPaused ? "Resume" : "Pause") watching \(folder.name)")
            }
            HStack(spacing: 12) {
                Text(folder.includeSubfolders ? "Includes subfolders" : "This folder only")
                if folder.organizeNewAssets { Label("Automatic labels", systemImage: "sparkles") }
                if let scan = folder.lastScan { Text("Checked \(scan.formatted(date: .omitted, time: .shortened))") }
            }.font(.panelFootnote).foregroundStyle(palette.secondary)
            if let error = folder.lastError {
                Text(error).font(.panelBody).foregroundStyle(.orange).lineLimit(3)
            }
        }.padding(16).background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerCard))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerCard).stroke(palette.line))
    }

    private func isScanning(_ folder: WatchedFolder) -> Bool {
        model.isScanningFolders && !folder.isPaused && !folder.isUnavailable && (model.scanningFolderID == nil || model.scanningFolderID == folder.id)
    }
    private func statusState(_ folder: WatchedFolder) -> ActivityState {
        if folder.isPaused { return .idle }
        if isScanning(folder) { return .working }
        if folder.isUnavailable || folder.lastError != nil { return .failure }
        return folder.lastScan == nil || folder.pendingCount > 0 ? .idle : .success
    }
    private func statusText(_ folder: WatchedFolder) -> String {
        if folder.isPaused { return "Paused" }
        if isScanning(folder) {
            if let progress = model.watchedProgress[folder.id] {
                if progress.settlingFiles > 0 && progress.readyFiles == 0 { return "Waiting for files to finish copying…" }
                return "Indexing \(folder.name)…"
            }
            return "Discovering files…"
        }
        if folder.isUnavailable { return "Unavailable · reconnect the folder or drive" }
        if folder.lastError != nil { return "Needs attention · will retry automatically" }
        if folder.pendingCount > 0 { return "\(folder.pendingCount) files waiting to finish or be indexed" }
        if folder.lastScan == nil { return "Ready for its first scan" }
        return folder.missingCount > 0 ? "Up to date · \(folder.missingCount) missing sources" : "Up to date"
    }
}

private struct WatchedFolderOptionsView: View {
    @Bindable var model: LibraryModel
    let folder: WatchedFolder
    @Environment(\.dismiss) private var dismiss
    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }
    @State private var recursive: Bool
    @State private var organize: Bool
    @State private var saving = false
    init(model: LibraryModel, folder: WatchedFolder) {
        self.model = model; self.folder = folder
        _recursive = State(initialValue: folder.includeSubfolders)
        _organize = State(initialValue: folder.organizeNewAssets)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Options for “\(folder.name)”").font(.system(size: 23, design: .serif))
            WatchChoiceRow(title: "Include subfolders", detail: "Existing entries stay in Atelier when subfolders are excluded.", selected: $recursive)
            WatchChoiceRow(title: "Generate labels automatically", detail: "Applies to new assets using your existing provider and permissions.", selected: $organize)
            if let error = model.watchedFolderError { Text(error).font(.panelBody).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(saving ? "Saving…" : "Save options") {
                    saving = true
                    Task {
                        if await model.updateWatchedFolderOptions(folder, recursive: recursive, organize: organize) { dismiss() }
                        saving = false
                    }
                }.buttonStyle(WatchButtonStyle(primary: true)).disabled(saving || model.isScanningFolders)
            }
        }.padding(28).frame(width: 500).background(palette.canvas)
            .foregroundStyle(palette.ink).buttonStyle(WatchButtonStyle())
            .environment(\.palette, palette)
            .preferredColorScheme(model.effectiveColorScheme)
    }
}

/// The same setup tray changes content across three short steps. It uses
/// desktop-sized controls and only animates in direct response to a step.
struct WatchedFolderSetupView: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    private var palette: Palette { Palette(settings: model.appearance, systemDark: model.systemIsDark) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var urls: [URL] = []
    @State private var recursive = true
    @State private var existing = true
    @State private var organize = false
    @State private var saving = false

    init(model: LibraryModel, initialURLs: [URL] = [], initialStep: Int = 0) {
        self.model = model
        _urls = State(initialValue: initialURLs)
        _step = State(initialValue: min(2, max(0, initialStep)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                EyebrowLabel("CONNECT FOLDERS")
                Spacer()
                Text("\(step + 1) OF 3").font(.panelCount).foregroundStyle(palette.secondary)
            }
            Text(["Choose your sources.", "Make it yours.", "Ready to watch."][step])
                .font(.system(size: 27, design: .serif))
            Group {
                switch step {
                case 0:
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Select several folders at once. Atelier will read them without copying or changing the originals.")
                            .font(.system(size: 12)).foregroundStyle(palette.secondary)
                        Button("Choose folders…") {
                            let selected = LibraryModel.chooseWatchDirectories()
                            for url in selected where !urls.contains(url) { urls.append(url) }
                        }.buttonStyle(WatchButtonStyle()).accessibilityIdentifier("watch.choose")
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(urls, id: \.self) { url in
                                    HStack {
                                        Image(systemName: "folder").foregroundStyle(palette.accent)
                                        Text(url.path).font(.panelBody).lineLimit(2)
                                        Spacer()
                                        Button { urls.removeAll { $0 == url } } label: { Image(systemName: "xmark") }
                                            .buttonStyle(.plain).accessibilityLabel("Remove \(url.lastPathComponent) from selection")
                                    }
                                }
                            }
                        }.frame(maxHeight: 170)
                    }
                case 1:
                    VStack(spacing: 12) {
                        WatchChoiceRow(title: "Include subfolders", detail: "Watch the folders inside each selected source too.", selected: $recursive)
                        WatchChoiceRow(title: "Add existing files", detail: "Bring in what’s already there. Turn off to watch only future additions and changes.", selected: $existing)
                        WatchChoiceRow(title: "Generate labels automatically", detail: "Uses your existing AI provider and permissions for new assets. You can label them manually later.", selected: $organize)
                    }
                default:
                    VStack(alignment: .leading, spacing: 13) {
                        Label("\(urls.count) \(urls.count == 1 ? "folder" : "folders")", systemImage: "folder.badge.checkmark")
                            .font(.system(size: 18, weight: .medium)).foregroundStyle(palette.accent)
                        Text(recursive ? "Subfolders included" : "Selected folders only")
                        Text(existing ? "Existing files will be indexed" : "Only future additions and changes")
                        Text("Duplicates appear once in All assets. Tags and notes stay in Atelier if a source goes missing.")
                            .foregroundStyle(palette.secondary)
                        Text("Watching runs while Atelier is open and catches up when you reopen it.")
                            .foregroundStyle(palette.secondary)
                    }.font(.system(size: 12))
                }
            }.frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                .id(step).transition(.opacity)
            if let error = model.watchedFolderError {
                Label(error, systemImage: "exclamationmark.triangle").font(.panelBody).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                if step > 0 { Button("Back") { step -= 1 }.disabled(saving) }
                Spacer()
                Button {
                    if step < 2 { step += 1 }
                    else {
                        saving = true
                        Task {
                            if await model.addWatchedFolders(urls: urls, recursive: recursive, existing: existing, organize: organize) { dismiss() }
                            saving = false
                        }
                    }
                } label: {
                    OperationButtonLabel(title: saving ? "Connecting…" : step == 2 ? "Start watching" : "Continue",
                        symbol: step == 2 ? "folder.badge.plus" : "arrow.right", state: saving ? .working : .idle)
                }.buttonStyle(WatchButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(urls.isEmpty || saving || model.isScanningFolders)
                    .accessibilityIdentifier("watch.continue")
            }
        }.padding(28).frame(width: 560).background(palette.canvas).foregroundStyle(palette.ink).tint(palette.accent)
            .buttonStyle(WatchButtonStyle())
            .environment(\.palette, palette)
            .preferredColorScheme(model.effectiveColorScheme)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: step)
            .onAppear { model.watchedFolderError = nil }
    }
}

struct WatchProgressView: View {
    let progress: WatchedScanProgress
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ProgressView(value: Double(progress.checkedFiles), total: Double(max(1, progress.totalFiles)))
                .progressViewStyle(.linear).tint(palette.accent)
                .accessibilityLabel("Files checked")
                .accessibilityValue("\(progress.checkedFiles) of \(progress.totalFiles)")
            Text("\(progress.checkedFiles.formatted()) of \(progress.totalFiles.formatted()) files checked")
                .font(.panelCount).foregroundStyle(palette.ink)
            Text(summary).font(.panelBody).foregroundStyle(palette.secondary)
        }
    }
    private var summary: String {
        var parts = ["\(progress.addedFiles.formatted()) added", "\(progress.existingFiles.formatted()) already in Atelier"]
        if progress.updatedFiles > 0 { parts.append("\(progress.updatedFiles.formatted()) updated") }
        if progress.ignoredFiles > 0 { parts.append("\(progress.ignoredFiles.formatted()) skipped") }
        if progress.failedFiles > 0 { parts.append("\(progress.failedFiles.formatted()) need attention") }
        return parts.joined(separator: " · ")
    }
}

/// Native bordered controls can inherit a dark-window foreground over a
/// light custom canvas. Own both colors, including disabled states, instead
/// of combining platform button chrome with an unrelated palette override.
struct WatchButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled

    static func colors(palette: Palette, primary: Bool, enabled: Bool) -> (ink: Color, fill: Color) {
        if primary && enabled { return (palette.onAccent, palette.accent) }
        return (palette.ink, palette.sidebar)
    }

    func makeBody(configuration: Configuration) -> some View {
        let colors = Self.colors(palette: palette, primary: primary, enabled: enabled)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(colors.ink)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(colors.fill, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField).stroke(palette.line))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct WatchChoiceRow: View {
    let title: String
    let detail: String
    @Binding var selected: Bool
    @Environment(\.palette) private var palette
    var body: some View {
        Toggle(isOn: $selected) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 12, weight: .medium))
                Text(detail).font(.panelBody).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.toggleStyle(.checkbox).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.sidebar, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField).stroke(palette.line))
    }
}
