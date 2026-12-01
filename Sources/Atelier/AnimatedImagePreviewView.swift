import SwiftUI
import WebKit

struct AnimatedImagePreviewView: View {
    let url: URL
    let title: String
    var onClose: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                Spacer()
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            }.padding(16)
            AnimatedImageWebView(url: url).frame(minWidth: 720, minHeight: 440)
        }
        .background(Color.black.opacity(0.9))
        .dragToDismiss(onClose)
    }
}

private struct AnimatedImageWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.setValue(false, forKey: "drawsBackground")
        // Loading the file directly renders top-left on a white page; the
        // wrapper centers the image on the viewer's near-black letterbox.
        let html = """
        <!DOCTYPE html><html><head><style>
        html, body { margin: 0; height: 100%; background: transparent; }
        body { display: flex; align-items: center; justify-content: center; }
        img { max-width: 100%; max-height: 100vh; }
        </style></head>
        <body><img src="\(url.absoluteString)" alt=""></body></html>
        """
        view.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
