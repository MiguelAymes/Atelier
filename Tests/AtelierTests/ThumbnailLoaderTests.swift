import AppKit
import Testing
@testable import Atelier
@testable import AtelierCore

private func thumbnailAsset(_ index: Int) -> Asset {
    Asset(id: UUID(), name: "Image \(index)", originalName: "\(index).png", storedName: "\(index).png",
          kind: .image, byteCount: 1, width: 1200, height: 800, added: Date(), tags: [], notes: "",
          rating: 0, isFavorite: false, isTrashed: false, folderIDs: [], digest: "\(index)")
}

private actor DecodeGate {
    var calls: [URL] = []
    var active = 0
    var peak = 0
    var released = false
    var waiters: [CheckedContinuation<Void, Never>] = []
    func decode(_ url: URL) async -> RasterImage? {
        calls.append(url); active += 1; peak = max(peak, active)
        if !released { await withCheckedContinuation { waiters.append($0) } }
        active -= 1
        return nil
    }
    func release() {
        released = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

extension AtelierInteractionTests {
    @Test @MainActor func thumbnailsDecodePixelsCacheImmediatelyAndRespectRevisionAndLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try LibraryRepository(root: root)
        let asset = thumbnailAsset(0)
        let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor); context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let pixels = try #require(context.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]))
        try data.write(to: repository.thumbnailURL(for: asset))
        let loader = ThumbnailLoader()
        let image = try #require(await loader.image(asset: asset, repository: repository, revision: 0))
        // The first AppKit representation can report double the raster dimensions on Retina.
        let decoded = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(decoded.width == 640)
        #expect(decoded.height == 427)
        #expect(loader.cachedImage(asset: asset, repository: repository, revision: 0) === image)
        try FileManager.default.removeItem(at: repository.thumbnailURL(for: asset))
        #expect(await loader.image(asset: asset, repository: repository, revision: 0) === image)
        #expect(await loader.image(asset: asset, repository: repository, revision: 1) == nil)
        let other = try LibraryRepository(root: root.appendingPathComponent("Other"))
        #expect(loader.cachedImage(asset: asset, repository: other, revision: 0) == nil)
    }

    @Test @MainActor func thumbnailQueueBoundsWorkCoalescesRequestsAndDropsCancelledCells() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try LibraryRepository(root: root)
        let gate = DecodeGate()
        let loader = ThumbnailLoader(limit: 2, decode: { await gate.decode($0) })
        let assets = (0..<12).map(thumbnailAsset)
        // Return Void from task handles: NSImage stays on the main actor.
        let jobs = assets.map { asset in Task { @MainActor in _ = await loader.image(asset: asset, repository: repository, revision: 0) } }
        let duplicate = Task { @MainActor in _ = await loader.image(asset: assets[0], repository: repository, revision: 0) }
        let deadline = Date().addingTimeInterval(5)
        while await gate.calls.count < 2 && Date() < deadline { await Task.yield() }
        #expect(await gate.calls.count == 2)
        for job in jobs.dropFirst(2) { job.cancel() }
        for job in jobs.dropFirst(2) { await job.value }
        #expect(await gate.calls.count == 2)
        await gate.release()
        for job in jobs { await job.value }
        await duplicate.value
        #expect(await gate.peak == 2)
        #expect(await gate.calls.count == 2)
    }

    @Test @MainActor func moodboardMenuEligibilityPreservesStackSelectionAndInvalidatesAfterEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        var image = thumbnailAsset(0), video = thumbnailAsset(1), other = thumbnailAsset(2)
        video.kind = .video; other.kind = .video
        let stack = UUID(); image.stackID = stack; video.stackID = stack
        model.assets = [image, video, other]
        #expect(model.moodboardEligibleIDs == [image.id, video.id])
        #expect(model.moodboardImageIDs(for: [video.id]) == [image.id])
        model.assets[0].isTrashed = true
        #expect(model.moodboardEligibleIDs.isEmpty)
        #expect(model.moodboardImageIDs(for: [video.id]).isEmpty)
        model.assets[2].kind = .image
        #expect(model.moodboardEligibleIDs == [other.id])
    }
}
