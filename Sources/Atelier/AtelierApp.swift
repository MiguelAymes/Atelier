import SwiftUI
import AppKit
import AtelierCore

@main
struct AtelierApp: App {
    @State private var model: LibraryModel?
    @State private var startupError: String?
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let startupSettings = AtelierApp.readStartupSettings()

    private static func libraryRoot() -> URL {
        if let override = ProcessInfo.processInfo.environment["ATELIER_LIBRARY_PATH"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Atelier/Library", isDirectory: true)
    }

    private static func readStartupSettings() -> AutomationSettings? {
        let url = libraryRoot().appendingPathComponent("Automation.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AutomationSettings.self, from: data)
    }

    var body: some Scene {
        WindowGroup("Atelier") {
            Group {
                if let model { LibraryView(model: model) }
                else if let startupError {
                    ContentUnavailableView {
                        Label("The library couldn’t open", systemImage: "externaldrive.badge.exclamationmark")
                    } description: { Text(startupError).textSelection(.enabled) }
                } else {
                    ProgressView("Opening your library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette(settings: startupSettings,
                            systemDark: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark").canvas)
                        .preferredColorScheme(startupSettings?.colorScheme)
                }
            }
            .frame(minWidth: 980, minHeight: 640)
            .task {
                guard model == nil && startupError == nil else { return }
                do {
                    let model = LibraryModel(repository: try LibraryRepository(root: Self.libraryRoot()))
                    await model.load()
                    self.model = model
                    delegate.model = model
                } catch { startupError = error.localizedDescription }
            }
        }
        .defaultSize(width: 1360, height: 860)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model?.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(model == nil || model?.isOrganizing == true)
            }
            CommandGroup(after: .newItem) {
                Button("Import Files…") { model?.chooseImport() }.keyboardShortcut("i", modifiers: .command)
                    .disabled(model == nil || model?.isImporting == true)
                Button("New Folder…") { model?.presentNewFolder = true }.keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(model == nil)
                Button("Watched Folders…") { model?.presentWatchedFolders = true }.disabled(model == nil)
                Button("Quick Command…") { model?.presentCommandPalette = true }.keyboardShortcut("k", modifiers: .command)
                    .disabled(model == nil)
            }
            CommandGroup(after: .pasteboard) {
                Button("Move to Trash") { model?.trashSelected() }.keyboardShortcut(.delete, modifiers: .command)
                    .disabled(model?.selectedIDs.isEmpty != false || model?.scope == .trash)
            }
            CommandMenu("Assets") {
                Button(model?.libraryUndoActions.last.map { "Undo \($0.title)" } ?? "Undo Library Action") { model?.undoLastLibraryAction() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(model?.libraryUndoActions.isEmpty != false)
                Divider()
                Button("Organize Selected Assets") { if let model { model.organize(ids: Array(model.selectedIDs)) } }
                    .keyboardShortcut("o", modifiers: [.command, .shift]).disabled(model?.selectedIDs.isEmpty != false || model?.scope == .trash)
                Button("Organize Unprocessed Assets") { if let model { model.organize(ids: model.unorganizedIDs) } }
                    .disabled(model?.unorganizedIDs.isEmpty != false)
                Button("Organization Settings…") { model?.openSettings(.organization) }.disabled(model == nil || model?.isOrganizing == true)
                Divider()
                Button("Select All Assets in This View") { model?.selectAllVisibleAssets() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Select All Images in This View") { model?.selectAllVisibleImages() }
                    .disabled(model?.visibleAssets.contains(where: { $0.isVisualImage }) != true)
                Button("Deselect All") { model?.deselectAll() }.disabled(model?.selectedIDs.isEmpty != false)
                Button("Quick Look") { model?.preview() }.keyboardShortcut("y", modifiers: .command)
                    .disabled(model?.selectedAsset == nil)
                Button("Export Original…") { if let asset = model?.selectedAsset { model?.export(asset) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(model?.selectedIDs.count != 1)
                Button("Show Library in Finder") {
                    if let model { NSWorkspace.shared.open(model.repository.root) }
                }
                Divider()
                Button("Toggle Inspector") { model?.showInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
            }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: LibraryModel?
    private var isFinishing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AtelierIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isFinishing, let model else { return .terminateNow }
        isFinishing = true
        Task {
            await model.prepareToQuit()
            // Wait for an in-flight import before closing its database and copied files.
            while model.isImporting { try? await Task.sleep(for: .milliseconds(100)) }
            await model.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
