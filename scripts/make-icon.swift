import CoreGraphics
import ImageIO
import Foundation
import UniformTypeIdentifiers

// Regenerates the app icon from Resources/AtelierIcon.png into <output-dir>
// (Atelier.iconset + AppIcon.icns). Rendering goes through sips + iconutil,
// NOT NSImage: an NSImage.draw-based generator produced wrong artwork from
// this exact PNG on this host while sips renders it correctly — don't move
// back to NSImage drawing without knowing why.
//
// Grid fit: source artwork is full-bleed (opaque to the canvas edges), but
// macOS renders icns artwork unmasked, so full-bleed icons read ~24% larger
// than Apple's icon grid in the Dock. Before generating sizes, the artwork
// is scaled to 824x824 (sips) and blitted, unscaled, at (100,100) on a
// transparent 1024x1024 canvas — the standard macOS icon margins.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/AtelierIcon.png")
guard FileManager.default.fileExists(atPath: source.path) else { fatalError("Missing AtelierIcon.png") }

let iconset = output.appendingPathComponent("Atelier.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func run(_ tool: String, _ args: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = args
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { fatalError("\(tool) \(args) failed") }
}

// 1. Scale artwork to the grid size (sips = proven-correct resample path).
let artwork824 = iconset.appendingPathComponent("artwork-824.png")
try run("/usr/bin/sips", ["-s", "format", "png", "--resampleHeightWidth", "824", "824",
                          source.path, "--out", artwork824.path])

// 2. Blit, unscaled, onto a transparent 1024 canvas at the Apple grid inset.
// Pure CG bitblit (no resampling, context in the source's own sRGB space).
let fitted = iconset.appendingPathComponent("artwork-fitted.png")
guard let srcProvider = CGImageSourceCreateWithURL(artwork824 as CFURL, nil),
      let artwork = CGImageSourceCreateImageAtIndex(srcProvider, 0, nil) else {
    fatalError("Could not load scaled artwork")
}
let canvasSide = 1024, inset: Int = 100
let ctx = CGContext(data: nil, width: canvasSide, height: canvasSide,
                    bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.interpolationQuality = .none
ctx.draw(artwork, in: CGRect(x: inset, y: inset, width: artwork.width, height: artwork.height))
guard let composed = ctx.makeImage() else { fatalError("Compose failed") }
guard let dest = CGImageDestinationCreateWithURL(fitted as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create PNG destination")
}
CGImageDestinationAddImage(dest, composed, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("PNG write failed") }
try? FileManager.default.removeItem(at: artwork824)

// 3. Generate iconset sizes from the fitted canvas.
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        var name = "icon_\(size)x\(size)"
        if scale == 2 { name += "@2x" }
        try run("/usr/bin/sips", ["-s", "format", "png", "--resampleHeightWidth", "\(pixels)", "\(pixels)",
                                  fitted.path, "--out", iconset.appendingPathComponent("\(name).png").path])
    }
}
try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("AppIcon.icns").path])
try? FileManager.default.removeItem(at: fitted)
