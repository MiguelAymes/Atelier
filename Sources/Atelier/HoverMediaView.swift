import AppKit
import AVFoundation
import SwiftUI
import WebKit

/// AppKit keeps playback out of AVKit's SwiftUI bridge, which crashed in the full preview.
/// Paused AVPlayerLayer surface that seeks whenever the hover fraction
/// changes — the video scrubs under the cursor, Eagle-style.
struct ScrubVideoView: NSViewRepresentable {
    let player: AVQueuePlayer
    let fraction: CGFloat
    let playing: Bool

    func makeNSView(context: Context) -> ScrubVideoSurface {
        ScrubVideoSurface(player: player)
    }

    func updateNSView(_ view: ScrubVideoSurface, context: Context) {
        view.setPlaying(playing)
        view.scrub(to: Double(fraction))
    }
}

final class ScrubVideoSurface: NSView {
    private let player: AVQueuePlayer

    init(player: AVQueuePlayer) {
        self.player = player
        super.init(frame: .zero)
        wantsLayer = true
        let videoLayer = AVPlayerLayer(player: player)
        videoLayer.videoGravity = .resizeAspect
        layer = videoLayer
        player.pause()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setPlaying(_ playing: Bool) {
        if playing { player.play() } else { player.pause() }
    }

    func scrub(to fraction: Double) {
        let seconds = player.currentItem?.duration.seconds ?? 0
        guard seconds.isFinite, seconds > 0 else { return }
        let clamped = min(max(fraction, 0), 1)
        let target = CMTime(seconds: seconds * clamped, preferredTimescale: 600)
        let now = player.currentTime()
        guard abs(target.seconds - now.seconds) > 0.05 else { return }
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

struct HoverVideoView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> HoverVideoSurface { HoverVideoSurface(url: url) }
    func updateNSView(_ view: HoverVideoSurface, context: Context) {}
    static func dismantleNSView(_ view: HoverVideoSurface, coordinator: ()) { view.stop() }
}

final class HoverVideoSurface: NSView {
    private let player: AVQueuePlayer
    private let looper: AVPlayerLooper

    init(url: URL) {
        let player = AVQueuePlayer()
        self.player = player
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        super.init(frame: .zero)
        wantsLayer = true
        let videoLayer = AVPlayerLayer(player: player)
        videoLayer.videoGravity = .resizeAspect
        layer = videoLayer
        player.isMuted = true
        player.play()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func stop() {
        player.pause()
        (layer as? AVPlayerLayer)?.player = nil
    }
}

struct HoverGIFView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> HoverGIFSurface { HoverGIFSurface(url: url) }

    func updateNSView(_ view: HoverGIFSurface, context: Context) {}
    static func dismantleNSView(_ view: HoverGIFSurface, coordinator: ()) { view.stop() }
}

/// The still poster and animated image use the same aspect-fit rectangle.
/// Keeping that rectangle fixed prevents individual GIF frames from changing the thumbnail layout.
final class HoverGIFSurface: NSView {
    private let imageView = NSImageView()
    private let imageSize: NSSize

    init(url: URL) {
        let image = NSImage(contentsOf: url)
        imageSize = image?.size ?? NSSize(width: 1, height: 1)
        super.init(frame: .zero)
        imageView.image = image
        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageAlignment = .alignCenter
        addSubview(imageView)
        imageView.animates = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0, imageSize.width > 0, imageSize.height > 0 else { return }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        imageView.frame = NSRect(x: (bounds.width - size.width) / 2,
                                 y: (bounds.height - size.height) / 2,
                                 width: size.width, height: size.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func stop() {
        imageView.animates = false
        imageView.image = nil
    }
}

struct HoverWebMView: NSViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
        view.navigationDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("""
                const video = document.querySelector('video');
                if (video) {
                    video.controls = false;
                    video.muted = true;
                    video.loop = true;
                    video.autoplay = true;
                    video.style.width = '100%';
                    video.style.height = '100%';
                    video.style.objectFit = 'contain';
                    video.play();
                }
                """)
        }
    }
}
