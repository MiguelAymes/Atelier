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
        .dragToDismiss(onClose)
    }
}

private struct AnimatedImageWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // A loadHTMLString wrapper cannot read a local file through its
        // <img src="file://…"> tag. Load the image with WebKit's file access
        // API, then style the image document it creates.
        let style = """
        const style = document.createElement('style');
        style.textContent = `
            html, body { width: 100%; height: 100%; margin: 0 !important;
                background: transparent !important; overflow: hidden; }
            body { display: flex !important; align-items: center !important;
                justify-content: center !important; }
            img { display: block; max-width: 100vw !important;
                max-height: 100vh !important; object-fit: contain !important;
                margin: auto !important; }
        `;
        document.head.appendChild(style);
        """
        configuration.userContentController.addUserScript(
            WKUserScript(source: style, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
