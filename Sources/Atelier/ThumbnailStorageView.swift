import SwiftUI
import AtelierCore

struct ThumbnailStorageView: View {
    let model: LibraryModel
    @State private var bytes: Int64 = 0
    @State private var optimizing = false
    @State private var result = ""
    var body: some View {
        DisclosureGroup("Thumbnail storage · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))") {
            VStack(alignment: .leading, spacing: 8) {
                Text("One preview per asset, up to 640 pixels. Opaque previews use compressed JPEG when smaller; transparency stays PNG. Originals keep their full quality.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(optimizing ? "Optimizing…" : "Optimize existing thumbnail cache") {
                    optimizing = true
                    Task {
                        do {
                            let report = try await model.repository.optimizeThumbnailCache()
                            bytes = report.afterBytes; model.thumbnailRevision += 1
                            let saved = ByteCountFormatter.string(fromByteCount: max(0, report.beforeBytes - report.afterBytes), countStyle: .file)
                            result = "Optimized \(report.converted) previews · saved \(saved)"
                        } catch { result = error.localizedDescription }
                        optimizing = false
                    }
                }.disabled(optimizing)
                if !result.isEmpty { Text(result).font(.caption).textSelection(.enabled) }
            }.padding(.top, 8)
        }.task { bytes = (try? await model.repository.thumbnailCacheBytes()) ?? 0 }
    }
}
