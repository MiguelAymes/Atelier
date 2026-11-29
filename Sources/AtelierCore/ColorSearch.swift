import Foundation

/// Shared CIELAB color math for extraction and color search.
enum ColorMath {
    /// sRGB (0–255) to CIELAB (D65). Returns nil for malformed hex.
    static func lab(hex: String) -> (l: Double, a: Double, b: Double)? {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard raw.count == 6, let value = UInt64(raw, radix: 16) else { return nil }
        return labColor(red: Double((value >> 16) & 255), green: Double((value >> 8) & 255), blue: Double(value & 255))
    }

    static func labColor(red: Double, green: Double, blue: Double) -> (l: Double, a: Double, b: Double) {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let r = linear(red / 255), g = linear(green / 255), b = linear(blue / 255)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : (7.787 * t + 16 / 116) }
        return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    static func deltaE(_ lhs: (l: Double, a: Double, b: Double), _ rhs: (l: Double, a: Double, b: Double)) -> Double {
        ((lhs.l - rhs.l) * (lhs.l - rhs.l) + (lhs.a - rhs.a) * (lhs.a - rhs.a) + (lhs.b - rhs.b) * (lhs.b - rhs.b)).squareRoot()
    }
}

/// Color-similar search over the swatches extracted at import.
///
/// Eagle's shipped filter stores a `color` rule with a `value`, a `gray`
/// flag, and an `accuracy` slider (5–40, default 20); its distance predicate
/// lives in compiled `core.jsc` and could not be observed statically. This
/// implementation matches an asset when any of its extracted swatches lies
/// within `accuracy` ΔE (CIE76) of the query color, and treats the grayscale
/// preset as "every swatch is low-chroma".
public enum ColorSearch {
    public static let accuracyRange: ClosedRange<Int> = 5...40
    public static let defaultAccuracy = 20

    /// True when any stored swatch is within `accuracy` ΔE of the query.
    public static func matches(hexes: [String]?, query: String, accuracy: Int = defaultAccuracy) -> Bool {
        guard let queryLab = ColorMath.lab(hex: query) else { return false }
        let threshold = Double(accuracy)
        return (hexes ?? []).contains { hex in
            guard let swatch = ColorMath.lab(hex: hex) else { return false }
            return ColorMath.deltaE(swatch, queryLab) <= threshold
        }
    }

    /// True for image palettes with no saturated swatch at all.
    public static func isGrayscale(hexes: [String]?) -> Bool {
        let labs = (hexes ?? []).compactMap { ColorMath.lab(hex: $0) }
        guard !labs.isEmpty else { return false }
        return labs.allSatisfy { sqrt($0.a * $0.a + $0.b * $0.b) < 12 }
    }
}
