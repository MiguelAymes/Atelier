import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Atelier.iconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var representations: [Int: Data] = [:]

let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/AtelierIcon.png")
guard let source = NSImage(contentsOf: sourceURL) else { fatalError("Missing AtelierIcon.png") }

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        // Fill more of the Dock tile while keeping the transparent card silhouette.
        let zoom: CGFloat = size <= 32 ? 1.30 : 1.22
        let offset = CGFloat(pixels) * (1 - zoom) / 2
        source.draw(in: NSRect(x: offset, y: offset,
            width: CGFloat(pixels) * zoom, height: CGFloat(pixels) * zoom),
            from: .zero, operation: .copy, fraction: 1)
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Icon encoding failed") }
        let filename = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try png.write(to: output.appendingPathComponent(filename))
        representations[pixels] = png
    }
}

// ICNS is a length-prefixed collection of PNG representations. Writing the container
// directly also works on hosts where iconutil's image conversion service is unavailable.
func bigEndian(_ number: Int) -> Data {
    var value = UInt32(number).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}
let types = [16: "icp4", 32: "icp5", 64: "icp6", 128: "ic07", 256: "ic08", 512: "ic09", 1024: "ic10"]
var chunks = Data()
for pixels in types.keys.sorted() {
    if let png = representations[pixels], let type = types[pixels] {
        chunks.append(Data(type.utf8))
        chunks.append(bigEndian(png.count + 8))
        chunks.append(png)
    }
}
var icon = Data("icns".utf8)
icon.append(bigEndian(chunks.count + 8))
icon.append(chunks)
try icon.write(to: output.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
