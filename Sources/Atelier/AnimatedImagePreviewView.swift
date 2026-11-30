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
                Text(title).font(.headline).foregroundStyle(palette.ink).lineLimit(1)
                Spacer()
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            AnimatedImageWebView(url: url).frame(minWidth: 720, minHeight: 440)
        }
        .dragToDismiss(onClose)
    }
}

private struct AnimatedImageWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
