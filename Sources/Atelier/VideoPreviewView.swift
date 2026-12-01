import AppKit
import AVKit
import SwiftUI
import WebKit

struct VideoPreviewView: View {
    let url: URL
    let title: String
    var onClose: () -> Void
    @Environment(\.palette) private var palette
    @State private var player: AVPlayer

    init(url: URL, title: String, onClose: @escaping () -> Void) {
        self.url = url
        self.title = title
        self.onClose = onClose
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                Spacer()
                Button("Open in player") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Button("Done") { onClose() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
            }.padding(16)
            Group {
                if url.pathExtension.lowercased() == "webm" { WebMPlayer(url: url) }
                else { NativeVideoPlayer(player: player) }
            }.frame(minWidth: 720, minHeight: 440)
        }
        .background(Color.black.opacity(0.9))
        .dragToDismiss(onClose)
        .onAppear { if url.pathExtension.lowercased() != "webm" { player.play() } }
        .onDisappear { player.pause() }
    }
}

private struct WebMPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}

private struct NativeVideoPlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}
