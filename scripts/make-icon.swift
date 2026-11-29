import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Atelier.iconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var representations: [Int: Data] = [:]

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        let s = CGFloat(pixels) / 1024
        let transform = AffineTransform(scale: s)
        (transform as NSAffineTransform).concat()
        NSColor(calibratedRed: 0.18, green: 0.23, blue: 0.19, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 55, y: 55, width: 914, height: 914), xRadius: 205, yRadius: 205).fill()
        for index in 0..<3 {
            let x = CGFloat(230 + index * 60)
            let y = CGFloat(270 + index * 65)
            NSColor(calibratedRed: 0.58 + Double(index) * 0.13, green: 0.64 + Double(index) * 0.11,
                blue: 0.53 + Double(index) * 0.15, alpha: 1).setFill()
            let sheet = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 445, height: 370), xRadius: 35, yRadius: 35)
            sheet.fill()
            NSColor(calibratedRed: 0.18, green: 0.23, blue: 0.19, alpha: 1).setStroke()
            sheet.lineWidth = 14
            sheet.stroke()
        }
        NSColor(calibratedRed: 0.30, green: 0.39, blue: 0.30, alpha: 1).setFill()
        let hill = NSBezierPath()
        hill.move(to: NSPoint(x: 385, y: 445))
        hill.line(to: NSPoint(x: 515, y: 610))
        hill.line(to: NSPoint(x: 615, y: 500))
        hill.line(to: NSPoint(x: 680, y: 560))
        hill.line(to: NSPoint(x: 755, y: 445))
        hill.close()
        hill.fill()
        NSBezierPath(ovalIn: NSRect(x: 645, y: 630, width: 50, height: 50)).fill()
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
