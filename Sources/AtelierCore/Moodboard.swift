import Foundation

public struct BoardItem: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var assetID: UUID?
    public var note: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(assetID: UUID? = nil, note: String = "", x: Double = 60, y: Double = 60, width: Double = 240, height: Double = 180) {
        self.assetID = assetID; self.note = note; self.x = x; self.y = y; self.width = width; self.height = height
    }

    public mutating func move(x: Double, y: Double) {
        self.x = min(max(0, x), max(0, 1600 - width))
        self.y = min(max(0, y), max(0, 1000 - height))
    }

    public mutating func resize(width: Double, height: Double) {
        if assetID != nil {
            let proposed = max(width / self.width, height / self.height)
            let maximum = min((1600 - x) / self.width, (1000 - y) / self.height)
            let minimum = min(maximum, max(24 / self.width, 24 / self.height))
            let scale = min(maximum, max(minimum, proposed))
            self.width *= scale; self.height *= scale
        } else {
            self.width = min(max(80, width), 1600 - x)
            self.height = min(max(50, height), 1000 - y)
        }
    }
}

public struct Moodboard: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var items: [BoardItem] = []
    /// Optional so boards saved before background colors remain readable.
    public var backgroundHex: String? = nil
    public var backgroundRGB: (red: Double, green: Double, blue: Double) {
        let raw = (backgroundHex ?? "F5F2EB").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = raw.count == 6 ? UInt64(raw, radix: 16) ?? 0xF5F2EB : 0xF5F2EB
        return (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }
    public var usesLightText: Bool {
        let rgb = backgroundRGB
        return 0.2126 * rgb.red + 0.7152 * rgb.green + 0.0722 * rgb.blue < 0.45
    }
    public init(name: String) { self.name = name }

    @discardableResult public mutating func addImages(_ ids: [UUID], aspectRatios: [UUID: Double]) -> Int {
        var existing = Set(items.compactMap(\.assetID))
        let fresh = ids.filter { existing.insert($0).inserted }
        items.append(contentsOf: fresh.map { BoardItem(assetID: $0) })
        if !fresh.isEmpty { arrange(aspectRatios: aspectRatios) }
        return fresh.count
    }

    /// Justified rows keep each image's true width/height ratio. Choose the
    /// row count that uses the most canvas area, then fit the whole layout
    /// uniformly. Blank space belongs to the board, never an image frame.
    public mutating func arrange(aspectRatios: [UUID: Double]) {
        guard !items.isEmpty else { return }
        let margin = 24.0
        let gap = min(16.0, 200 / sqrt(Double(items.count)))
        let width = 1600.0 - 2 * margin, height = 1000.0 - 2 * margin
        let ratios = items.map { item -> Double in
            guard let id = item.assetID else { return 1.8 }
            let ratio = aspectRatios[id] ?? 1
            return ratio.isFinite && ratio > 0 ? ratio : 1
        }
        var bestRows: [(Range<Int>, Double)] = []
        var bestScale = 1.0, bestArea = -1.0
        for rowCount in 1...items.count {
            var rows: [(Range<Int>, Double)] = []
            var index = 0, naturalHeight = gap * Double(rowCount - 1)
            var area = 0.0
            for row in 0..<rowCount {
                let count = items.count / rowCount + (row < items.count % rowCount ? 1 : 0)
                let range = index..<(index + count)
                let available = width - gap * Double(count - 1)
                guard available > 0 else { rows = []; break }
                let rowHeight = available / ratios[range].reduce(0, +)
                rows.append((range, rowHeight))
                naturalHeight += rowHeight
                area += available * rowHeight
                index += count
            }
            guard !rows.isEmpty else { continue }
            let scale = min(1, height / naturalHeight)
            let fittedArea = area * scale * scale
            if fittedArea > bestArea { bestArea = fittedArea; bestRows = rows; bestScale = scale }
        }
        let naturalHeight = bestRows.reduce(0) { $0 + $1.1 } + gap * Double(max(0, bestRows.count - 1))
        var y = margin + (height - naturalHeight * bestScale) / 2
        for (range, naturalRowHeight) in bestRows {
            var x = margin + (width - width * bestScale) / 2
            for i in range {
                items[i].x = x; items[i].y = y
                items[i].width = naturalRowHeight * ratios[i] * bestScale
                items[i].height = naturalRowHeight * bestScale
                x += items[i].width + gap * bestScale
            }
            y += (naturalRowHeight + gap) * bestScale
        }
    }
}
