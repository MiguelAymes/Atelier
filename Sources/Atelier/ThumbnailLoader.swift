import AppKit
import SwiftUI
import AtelierCore

/// Keeps disk probes and eager pixel decoding off the UI thread. At most four
/// decodes run at once; repeated requests share work and abandoned queued cells
/// are removed instead of delaying the cards currently on screen.
@MainActor final class ThumbnailLoader {
    static let shared = ThumbnailLoader()
    private let cache = NSCache<NSString, NSImage>()
    private let limit: Int
    private let decode: @Sendable (URL) async -> RasterImage?
    private struct Request {
        let asset: Asset
        let repository: LibraryRepository
        var waiters: [UUID: CheckedContinuation<RasterImage?, Never>]
        var running = false
    }
    private var requests: [String: Request] = [:]
    private var queue: [String] = []
    private var running = 0

    init(limit: Int = 4, decode: @escaping @Sendable (URL) async -> RasterImage? = {
        RasterImage.load($0, maxPixelSize: 640)
    }) {
        self.limit = max(1, limit)
        self.decode = decode
        cache.totalCostLimit = 256 << 20
    }

    private func key(_ asset: Asset, _ repository: LibraryRepository, _ revision: Int) -> String {
        "\(repository.root.path)/\(asset.id)-\(revision)"
    }

    func cachedImage(asset: Asset, repository: LibraryRepository, revision: Int) -> NSImage? {
        cache.object(forKey: key(asset, repository, revision) as NSString)
    }

    func image(asset: Asset, repository: LibraryRepository, revision: Int) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let key = key(asset, repository, revision)
        if let image = cache.object(forKey: key as NSString) { return image }
        let waiter = UUID()
        let pixels: RasterImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if requests[key] != nil {
                    requests[key]?.waiters[waiter] = continuation
                } else {
                    requests[key] = Request(asset: asset, repository: repository, waiters: [waiter: continuation])
                    queue.append(key)
                }
                startWork()
            }
        } onCancel: {
            Task { @MainActor in self.cancel(key: key, waiter: waiter) }
        }
        guard !Task.isCancelled else { return nil }
        return cache.object(forKey: key as NSString) ?? pixels.map { NSImage(cgImage: $0.image, size: .zero) }
    }

    private func cancel(key: String, waiter: UUID) {
        requests[key]?.waiters.removeValue(forKey: waiter)?.resume(returning: nil)
        if let request = requests[key], request.waiters.isEmpty && !request.running {
            requests.removeValue(forKey: key)
            queue.removeAll { $0 == key }
        }
    }

    private func startWork() {
        while running < limit, !queue.isEmpty {
            let key = queue.removeFirst()
            guard var request = requests[key] else { continue }
            request.running = true
            requests[key] = request
            running += 1
            let asset = request.asset, repository = request.repository, decode = decode
            Task {
                let pixels = await Task.detached(priority: .userInitiated) {
                    await decode(repository.thumbnailURL(for: asset))
                }.value
                let image = pixels.map { NSImage(cgImage: $0.image, size: .zero) }
                if let pixels, let image {
                    cache.setObject(image, forKey: key as NSString,
                                    cost: pixels.image.bytesPerRow * pixels.image.height)
                }
                let finished = requests.removeValue(forKey: key)
                running -= 1
                for waiter in finished?.waiters.values ?? [:].values { waiter.resume(returning: pixels) }
                startWork()
            }
        }
    }
}

private struct AssetGridIsScrollingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var assetGridIsScrolling: Bool {
        get { self[AssetGridIsScrollingKey.self] }
        set { self[AssetGridIsScrollingKey.self] = newValue }
    }
}

struct AssetGridScrollActivity: ViewModifier {
    @State private var scrolling = false
    func body(content: Content) -> some View {
        content.environment(\.assetGridIsScrolling, scrolling)
            .onScrollPhaseChange { _, phase in scrolling = phase.isScrolling }
    }
}
