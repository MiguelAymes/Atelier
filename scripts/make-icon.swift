import Foundation

// Regenerates the app icon from Resources/AtelierIcon.png into <output-dir>
// (Atelier.iconset + AppIcon.icns). Rendering goes through sips + iconutil,
// NOT NSImage: an NSImage.draw-based generator produced wrong artwork from
// this exact PNG on this host while sips renders it correctly — don't move
// back to NSImage drawing without knowing why.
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

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        var name = "icon_\(size)x\(size)"
        if scale == 2 { name += "@2x" }
        try run("/usr/bin/sips", ["-s", "format", "png", "--resampleHeightWidth", "\(pixels)", "\(pixels)",
                                  source.path, "--out", iconset.appendingPathComponent("\(name).png").path])
    }
}
try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("AppIcon.icns").path])
