import AVFoundation
import Foundation
import PDFKit
import ImageIO
import UniformTypeIdentifiers

/// Creates a still poster without changing the managed original.
public enum MediaThumbnail {
    public static func image(source: URL, destination: URL, maxPixelSize: Int = 640) -> (Int?, Int?, [String]?) {
        if VectorImage.supports(source) {
            guard let preview = VectorImage.load(source, maxPixelSize: maxPixelSize),
                  writePNG(preview.image, to: destination) else { return (nil, nil, nil) }
            return (preview.width, preview.height, DominantColors.extract(from: preview.image))
        }
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else { return (nil, nil, nil) }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int
        let height = properties?[kCGImagePropertyPixelHeight] as? Int
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary),
              writePNG(image, to: destination) else { return (width, height, nil) }
        return (width, height, DominantColors.extract(from: image))
    }

    /// First page of a PDF as the thumbnail, with its dominant colors so
    /// PDFs participate in the color filter like images do.
    public static func pdf(source: URL, destination: URL, maxPixelSize: Int = 640) -> (Int?, Int?, [String]?) {
        guard let document = PDFDocument(url: source), let page = document.page(at: 0) else { return (nil, nil, nil) }
        let bounds = page.bounds(for: .mediaBox)
        let nsImage = page.thumbnail(of: CGSize(width: maxPixelSize, height: maxPixelSize), for: .mediaBox)
        if let image = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            _ = writePNG(image, to: destination)
            return (Int(bounds.width.rounded()), Int(bounds.height.rounded()), DominantColors.extract(from: image))
        }
        return (Int(bounds.width.rounded()), Int(bounds.height.rounded()), nil)
    }

    public static func video(source: URL, destination: URL) -> (Int?, Int?) {
        let asset = AVURLAsset(url: source)
        let seconds = asset.duration.seconds
        let capture = seconds.isFinite && seconds > 0 ? min(10, seconds / 3) : 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        for time in [capture, 0] {
            if let image = try? generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil),
               writePNG(image, to: destination) {
                let track = asset.tracks(withMediaType: .video).first
                let size = track?.naturalSize.applying(track?.preferredTransform ?? .identity)
                return (size.map { Int(abs($0.width)) }, size.map { Int(abs($0.height)) })
            }
        }
        // AVFoundation cannot decode every imported container. An installed FFmpeg
        // provides a local fallback; failure leaves the original import intact.
        for binary in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"] where FileManager.default.isExecutableFile(atPath: binary) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["-nostdin", "-hide_banner", "-loglevel", "error", "-ss", String(capture), "-i", source.path,
                "-frames:v", "1", "-vf", "scale=640:640:force_original_aspect_ratio=decrease", "-y", destination.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run(); process.waitUntilExit() } catch { continue }
            if process.terminationStatus == 0, FileManager.default.fileExists(atPath: destination.path) {
                return (nil, nil)
            }
        }
        return (nil, nil)
    }

    private static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target)
    }
}
