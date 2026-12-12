import AppKit
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

private func relativeLuminance(_ color: Color) throws -> Double {
    let rgb = try #require(NSColor(color).usingColorSpace(.sRGB))
    func linear(_ channel: CGFloat) -> Double {
        let c = Double(channel)
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return linear(rgb.redComponent) * 0.2126 + linear(rgb.greenComponent) * 0.7152 + linear(rgb.blueComponent) * 0.0722
}

extension AtelierInteractionTests {
    @Test @MainActor func watchedButtonsHaveReadableTextInBothThemesAndDisabledStates() throws {
        for scheme in ["light", "dark"] {
            for accent in ["#4C634D", "#A8BEA4", "#FFFFFF", "#000000", "#FFFF00"] {
                var settings = AutomationSettings(); settings.colorSchemeName = scheme; settings.accentHex = accent
                let palette = Palette(settings: settings, systemDark: scheme == "dark")
                for primary in [false, true] {
                    for enabled in [false, true] {
                        let colors = WatchButtonStyle.colors(palette: palette, primary: primary, enabled: enabled)
                        let a = try relativeLuminance(colors.ink), b = try relativeLuminance(colors.fill)
                        let contrast = (max(a, b) + 0.05) / (min(a, b) + 0.05)
                        #expect(contrast >= 4.5)
                    }
                }
            }
        }
    }

    @Test @MainActor func watchedOneJobDrainsReadyBatchesAndFinishesWithAccurateProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        for index in 0..<100 { try Data("file \(index)".utf8).write(to: input.appendingPathComponent("\(index).txt")) }
        let repository = try LibraryRepository(root: root.appendingPathComponent("Library"))
        let folder = WatchedFolder(url: input)
        _ = try await repository.addWatchedFolders([folder])
        let model = LibraryModel(repository: repository)
        model.watchedFolders = [folder]
        let start = Date()
        await model.scanWatchedFolders()
        #expect(!model.isScanningFolders)
        #expect(model.assets.count == 100)
        let progress = try #require(model.watchedProgress[folder.id])
        #expect(progress.totalFiles == 100 && progress.checkedFiles == 100 && progress.isComplete)
        #expect(progress.addedFiles == 100 && progress.existingFiles == 0)
        #expect(progress.readyFiles == 0 && progress.settlingFiles == 0)
        print("PERF continuous 100-file indexing job: \(Date().timeIntervalSince(start)) seconds")
        await model.prepareToQuit()
    }

    @Test @MainActor func watchedPauseRequestsApplyAtBatchBoundariesAndResumeTheSameProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        for index in 0..<80 { try Data("file \(index)".utf8).write(to: input.appendingPathComponent("\(index).txt")) }
        let repository = try LibraryRepository(root: root.appendingPathComponent("Library"))
        let folder = WatchedFolder(url: input)
        _ = try await repository.addWatchedFolders([folder])
        let model = LibraryModel(repository: repository)
        model.watchedFolders = [folder]
        let job = Task { @MainActor in await model.scanWatchedFolders() }
        while !model.isScanningFolders { await Task.yield() }
        await model.pauseWatchedFolder(folder)
        await job.value
        let paused = try #require(model.watchedFolders.first)
        #expect(paused.isPaused && !model.isScanningFolders)
        #expect(model.assets.count < 80)
        #expect(model.folderPauseRequests.isEmpty)
        await model.pauseWatchedFolder(paused)
        #expect(model.assets.count == 80 && model.watchedFolders.first?.isPaused == false)
        #expect(model.watchedProgress[folder.id]?.checkedFiles == 80)
        await model.prepareToQuit()
    }

    @Test @MainActor func renderWatchedSetupThemesAndProgressForVisualReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = URL(fileURLWithPath: "/private/tmp/atelier-watch-colors")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        for scheme in ["light", "dark"] {
            var settings = AutomationSettings(); settings.colorSchemeName = scheme
            model.appearance = settings
            let palette = Palette(settings: settings, systemDark: scheme == "dark")
            func render<V: View>(_ view: V, name: String) async throws {
                let content = view.environment(\.palette, palette).environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                let host = NSHostingView(rootView: content)
                let size = host.fittingSize
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                window.contentView = host
                window.orderBack(nil)
                defer { window.close() }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
                host.layoutSubtreeIfNeeded()
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: output.appendingPathComponent(name + ".png"))
            }
            for step in 0...2 {
                try await render(WatchedFolderSetupView(model: model, initialURLs: [URL(fileURLWithPath: "/Example/Inspiration")], initialStep: step), name: "\(scheme)-step-\(step)")
            }
            try await render(WatchedFolderSetupView(model: model), name: "\(scheme)-disabled")
            let progress = WatchedScanProgress(totalFiles: 2800, checkedFiles: 1696, addedFiles: 120, existingFiles: 1576,
                updatedFiles: 0, ignoredFiles: 0, readyFiles: 1104, settlingFiles: 0, failedFiles: 0)
            try await render(WatchProgressView(progress: progress).padding(24).frame(width: 560).background(palette.canvas), name: "\(scheme)-progress")
        }
    }
}

extension AtelierInteractionTests {
    @Test @MainActor func watchedSetupUsesTheModelPaletteWhenASheetDoesNotInheritIt() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        var settings = AutomationSettings()
        settings.colorSchemeName = "dark"; settings.backgroundHex = "#18171D"; settings.accentHex = "#DAC09E"
        model.appearance = settings
        let host = NSHostingView(rootView: WatchedFolderSetupView(model: model)
            .environment(\.palette, Palette(settings: nil, systemDark: false)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 450), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let actual = try #require(bitmap.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
        let expected = try #require(NSColor(Palette(settings: settings, systemDark: true).canvas).usingColorSpace(.sRGB))
        let fallback = try #require(NSColor(Palette(settings: nil, systemDark: false).canvas).usingColorSpace(.sRGB))
        func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
            abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
        }
        // Cached windows use the display profile. Assert the intended theme
        // identity rather than requiring byte-exact sRGB channel values.
        #expect(distance(actual, expected) * 4 < distance(actual, fallback))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "/private/tmp/atelier-watch-colors/custom-dark-setup.png"))
    }
}
