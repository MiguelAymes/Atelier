import AppKit
import AVKit
import SwiftUI
import WebKit

struct VideoPreviewView: View {
    let url: URL
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL, title: String) {
        self.url = url
        self.title = title
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button("Open in player") { NSWorkspace.shared.open(url) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Group {
                if url.pathExtension.lowercased() == "webm" { WebMPlayer(url: url) }
                else { NativeVideoPlayer(player: player) }
            }.frame(minWidth: 720, minHeight: 440)
        }
        .dragToDismiss()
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
