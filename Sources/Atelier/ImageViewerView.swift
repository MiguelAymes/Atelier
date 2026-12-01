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
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                Spacer()
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            }.padding(16)
            ZoomableImage(image: image)
                .frame(minWidth: 720, minHeight: 440)
        }
        // Letterbox: near-black with 10% transparency, per the viewer spec.
        .background(Color.black.opacity(0.9))
        .task { image = NSImage(contentsOf: url) }
        .dragToDismiss(onClose)
    }
}

struct ZoomableImage: View {
    let image: NSImage?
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
                                let next = min(max(baseScale * value, 1), 6)
                                if next == 1 && scale > 1 { panResetID = UUID() }
                                scale = next
                            }
                            .onEnded { _ in baseScale = scale }
                    )
                    .onTapGesture(count: 2) {
                        let reset = { scale = 1; baseScale = 1; panResetID = UUID() }
                        if reduceMotion { reset() } else { withAnimation(.spring(duration: 0.3, bounce: 0.15), reset) }
                    }
            }
        }
    }
}
