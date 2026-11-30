import SwiftUI

/// Full-window image viewer: pinch to zoom, drag to pan, double-click to
/// reset, drag down to dismiss when at 1x.
struct ImageViewerView: View {
    let url: URL
    let title: String
    var onClose: () -> Void
    @Environment(\.palette) private var palette
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).foregroundStyle(palette.ink).lineLimit(1)
                Spacer()
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            ZoomableImage(image: image)
                .frame(minWidth: 720, minHeight: 440)
                .background(palette.canvas.opacity(0.4))
        }
        .task { image = NSImage(contentsOf: url) }
        .dragToDismiss(onClose)
    }
}

struct ZoomableImage: View {
    let image: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var steadyOffset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // scaleEffect is center-anchored, so pinching zooms at the
            // middle of the view instead of growing from a corner.
            .scaleEffect(scale)
            .offset(x: steadyOffset.width + dragOffset.width, y: steadyOffset.height + dragOffset.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = min(max(baseScale * value, 1), 6)
                    }
                    .onEnded { _ in baseScale = scale }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        guard scale > 1.01 else { return }
                        dragOffset = value.translation
                    }
                    .onEnded { _ in
                        steadyOffset.width += dragOffset.width
                        steadyOffset.height += dragOffset.height
                        dragOffset = .zero
                    }
            )
            .onTapGesture(count: 2) {
                let reset = {
                    scale = 1; baseScale = 1; steadyOffset = .zero; dragOffset = .zero
                }
                if reduceMotion { reset() } else { withAnimation(.spring(duration: 0.3, bounce: 0.15), reset) }
            }
        }
    }
}
