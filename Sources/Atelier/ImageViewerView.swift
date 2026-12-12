import SwiftUI
import AtelierCore

/// Full-window image viewer: pinch to zoom, drag to pan, double-click to
/// reset, drag down to dismiss when at 1x.
struct ImageViewerView: View {
    let url: URL
    let thumbnailURL: URL
    let title: String
    let position: Int
    let total: Int
    var onClose: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: NSImage?
    @State private var loadWarning: String?
    @State private var zoomRequest = ZoomRequest(mode: .fit)
    @State private var entranceScale: CGFloat = 0.88

    init(url: URL, thumbnailURL: URL, title: String, position: Int, total: Int, onClose: @escaping () -> Void) {
        self.url = url
        self.thumbnailURL = thumbnailURL
        self.title = title
        self.position = position
        self.total = total
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                Spacer()
                Text("\(position) / \(total)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                    .accessibilityLabel("Image \(position) of \(total)")
                    .padding(.trailing, 12)
                Button("Fit") { zoomRequest = ZoomRequest(mode: .fit) }
                    .help("Fit image in window")
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Button("Actual Size") { zoomRequest = ZoomRequest(mode: .actual) }
                    .help("Show image at its original pixel size")
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            }.padding(16)
            if let loadWarning {
                Label(loadWarning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.white).padding(8)
            }
            ZoomableImage(image: image, zoomRequest: zoomRequest)
                .frame(minWidth: 720, minHeight: 440)
                .scaleEffect(entranceScale)
                .overlay {
                    if image == nil, loadWarning != nil {
                        ContentUnavailableView("Image unavailable", systemImage: "photo.badge.exclamationmark",
                            description: Text("Locate the original file, then reopen the preview."))
                            .foregroundStyle(.white).background(.black)
                    }
                }
        }
        .task(id: url) {
            let thumbnailURL = thumbnailURL, originalURL = url
            let thumbnail = await Task.detached(priority: .userInitiated) { RasterImage.load(thumbnailURL) }.value
            guard !Task.isCancelled else { return }
            if let thumbnail { image = NSImage(cgImage: thumbnail.image, size: .zero) }
            if reduceMotion {
                entranceScale = 1
            } else {
                withAnimation(.spring(duration: 0.32, bounce: 0.12)) { entranceScale = 1 }
            }
            let original = await Task.detached(priority: .userInitiated) { RasterImage.load(originalURL) }.value
            guard !Task.isCancelled else { return }
            if let original { image = NSImage(cgImage: original.image, size: .zero) }
            else if originalURL.pathExtension.lowercased() == "ai", image == nil {
                loadWarning = "Save this file in Illustrator with ‘Create PDF Compatible File’ enabled, then import it again."
            } else { loadWarning = image == nil ? "The original and preview could not be opened." : "Original unavailable — showing a thumbnail preview." }
        }
        .dragToDismiss(onClose)
    }
}

struct ZoomRequest: Equatable {
    enum Mode: Equatable { case fit, actual }
    let id = UUID()
    let mode: Mode
}

struct ZoomableImage: View {
    let image: NSImage?
    let zoomRequest: ZoomRequest
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var panResetID = UUID()

    var body: some View {
        GeometryReader { geo in
            // Panning is the scroll view itself: when zoomed past 1x the
            // content overflows and two-finger trackpad drags pan natively.
            ScrollView([.horizontal, .vertical]) {
                Group {
                    if let image {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .id(panResetID)
            .overlay(alignment: .center) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = min(max(baseScale * value, 0.05), max(8, baseScale))
                                if next == 1 && scale > 1 { panResetID = UUID() }
                                scale = next
                            }
                            .onEnded { _ in baseScale = scale }
                    )
                    .modifier(ImmediateClick(doubleClick: {
                        let reset = { scale = 1; baseScale = 1; panResetID = UUID() }
                        if reduceMotion { reset() } else { withAnimation(.spring(duration: 0.3, bounce: 0.15), reset) }
                    }))
            }
            .onChange(of: zoomRequest) { _, request in applyZoom(request, in: geo.size) }
            .onChange(of: image?.size) { _, size in
                if size != nil && zoomRequest.mode == .actual { applyZoom(zoomRequest, in: geo.size) }
            }
        }
    }

    private func applyZoom(_ request: ZoomRequest, in size: CGSize) {
        let next: CGFloat
        switch request.mode {
        case .fit: next = 1
        case .actual:
            guard let image else { return }
            let width = CGFloat(image.representations.first?.pixelsWide ?? Int(image.size.width))
            let height = CGFloat(image.representations.first?.pixelsHigh ?? Int(image.size.height))
            guard width > 0, height > 0 else { return }
            // Image dimensions are pixels; SwiftUI geometry is in points.
            // One image pixel should occupy one display pixel.
            let backingScale = NSApp.keyWindow?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
            let fit = min(size.width / (width / backingScale), size.height / (height / backingScale))
            next = max(0.05, 1 / fit)
        }
        let apply = { scale = next; baseScale = next; panResetID = UUID() }
        if reduceMotion { apply() } else { withAnimation(.easeInOut(duration: 0.2), apply) }
    }
}
