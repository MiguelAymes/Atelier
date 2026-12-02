import SwiftUI
import AppKit
import AtelierCore

/// The Color chip in the filter bar and its Eagle-style search popover:
/// a saturation/value square with a hue slider, preset swatches, a hex
/// field with the system picker, and an accuracy slider. Selecting a color
/// filters the grid to assets whose extracted swatches are similar.
struct ColorFilterChip: View {
    @Bindable var model: LibraryModel
    @State private var isPresented = false
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Button { isPresented = true } label: { label }.buttonStyle(PressScale())
            if model.colorFilterActive {
                Button { model.clearColorFilter() } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(PressScale()).foregroundStyle(palette.secondary)
                .frame(width: 16, height: 16).contentShape(Rectangle())
                .help("Clear color filter")
                .accessibilityLabel("Clear color filter")
            }
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ColorSearchMenu(model: model)
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if model.colorFilterGrayscale {
                Image(systemName: "circle.lefthalf.filled").font(.system(size: 11))
            } else if let hex = model.colorFilterHex {
                Circle().fill(Color(hex: hex)).frame(width: 11, height: 11)
                    .overlay(Circle().stroke(palette.line))
            } else {
                Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(palette.line))
            }
            Text("Color").font(.system(size: 10, weight: .medium))
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(model.colorFilterActive ? palette.selected.opacity(0.65) : .clear, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(model.colorFilterActive ? palette.accent.opacity(0.6) : .clear, lineWidth: 1))
        .foregroundStyle(model.colorFilterActive ? palette.ink : palette.secondary)
    }
}

struct ColorSearchMenu: View {
    @Bindable var model: LibraryModel
    @State private var hue: Double = 0
    @State private var saturation: Double = 1
    @State private var brightness: Double = 1
    @State private var hexText = ""
    @Environment(\.palette) private var palette

    /// The presets Eagle ships: clear, grayscale, then a neutral and a
    /// saturated row. nil entries are the clear and grayscale actions.
    private static let presets: [String?] = [
        nil, "gray", "#111111", "#FFFFFF", "#9E9E9E", "#A48057", "#FC85B3",
        "#FF2727", "#FFA34B", "#FFD534", "#47C595", "#51C4C4", "#2B76E7", "#6D50ED"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            hsvPicker
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 7), spacing: 7) {
                ForEach(Array(Self.presets.enumerated()), id: \.offset) { _, preset in
                    presetSwatch(preset)
                }
            }
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)
                    .fill(currentColor)
                    .frame(width: 24, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line))
                TextField("#FF0000", text: $hexText)
                    .font(.system(size: 11, design: .monospaced)).textFieldStyle(.plain)
                    .onSubmit { apply(hexText) }
                    .onChange(of: hexText) { _, value in apply(value) }
                ColorPicker("", selection: Binding(
                    get: { currentColor },
                    set: { apply(Self.hex(from: $0)) }
                ), supportsOpacity: false).labelsHidden()
            }
            if model.colorFilterGrayscale {
                Text("Grayscale images").font(.system(size: 10)).foregroundStyle(palette.secondary)
            } else if model.colorFilterHex != nil {
                HStack(spacing: 10) {
                    Text("Accuracy").font(.system(size: 10)).foregroundStyle(palette.secondary)
                    Slider(value: accuracyBinding, in: 5...40).controlSize(.mini)
                    Text(model.colorAccuracy.formatted())
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.secondary).frame(width: 18)
                }
            }
        }
        .padding(14).frame(width: 226)
        .background(palette.elevated)
        .onAppear { syncPicker(with: model.colorFilterHex ?? "#FF0000") }
    }

    private var hsvPicker: some View {
        HStack(spacing: 9) {
            GeometryReader { geometry in
                let size = CGSize(width: geometry.size.width, height: 154)
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(Color(hue: hue, saturation: 1, brightness: 1))
                    LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    Circle()
                        .stroke(.white, lineWidth: 2).background(Circle().stroke(.black.opacity(0.55), lineWidth: 1.5))
                        .frame(width: 13, height: 13)
                        .position(x: saturation * size.width, y: (1 - brightness) * size.height)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    saturation = min(max(Double(value.location.x / size.width), 0), 1)
                    brightness = min(max(1 - Double(value.location.y / size.height), 0), 1)
                    commitPicker()
                })
            }
            GeometryReader { geometry in
                let height: CGFloat = 154
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)
                        .fill(LinearGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                            startPoint: .top, endPoint: .bottom))
                    Circle()
                        .stroke(.white, lineWidth: 2).background(Circle().stroke(.black.opacity(0.55), lineWidth: 1.5))
                        .frame(width: 15, height: 6)
                        .offset(y: CGFloat(hue) * height - 3)
                }
                .frame(width: 14, height: height)
                .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    hue = min(max(value.location.y / height, 0), 1)
                    commitPicker()
                })
            }
            .frame(width: 14)
        }
        .frame(height: 154)
    }

    private func presetSwatch(_ preset: String?) -> some View {
        Button {
            switch preset {
            case nil:
                model.clearColorFilter()
                syncPicker(with: "#FF0000")
                hexText = ""
            case "gray":
                model.colorFilterHex = nil
                model.colorFilterGrayscale = true
            case let hex?:
                model.colorFilterGrayscale = false
                model.colorFilterHex = hex
                syncPicker(with: hex)
                hexText = hex
            }
        } label: {
            Group {
                if preset == nil {
                    ZStack {
                        RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).fill(palette.sidebar)
                        Rectangle().fill(palette.secondary.opacity(0.8)).frame(width: 14, height: 1.5).rotationEffect(.degrees(-45))
                    }
                } else if preset == "gray" {
                    LinearGradient(colors: [Color(hex: "#FFFFFF"), Color(hex: "#777777"), Color(hex: "#111111")],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).fill(Color(hex: preset!))
                }
            }
            .frame(height: 22)
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(isActive(preset) ? palette.accent : palette.line,
                lineWidth: isActive(preset) ? 2 : 1))
        }
        .buttonStyle(PressScale())
        .help(preset == nil ? "Clear color filter" : preset == "gray" ? "Grayscale images" : preset!)
        .accessibilityLabel(preset == nil ? "Clear color filter" : preset == "gray" ? "Grayscale images" : "Filter by \(preset!)")
    }

    private func isActive(_ preset: String?) -> Bool {
        if preset == nil { return !model.colorFilterActive }
        if preset == "gray" { return model.colorFilterGrayscale }
        return preset == model.colorFilterHex && !model.colorFilterGrayscale
    }

    private var accuracyBinding: Binding<Double> {
        // The stored value is a ΔE tolerance (higher = looser matching); the
        // slider is inverted so sliding toward higher accuracy tightens it.
        Binding(get: { Double(45 - model.colorAccuracy) }, set: { model.colorAccuracy = 45 - Int($0.rounded()) })
    }

    private var currentColor: Color {
        model.colorFilterHex.map { Color(hex: $0) } ?? Color(hue: hue, saturation: saturation, brightness: brightness)
    }

    private func commitPicker() {
        model.colorFilterGrayscale = false
        let hex = Self.hex(fromHSV: hue, saturation, brightness)
        model.colorFilterHex = hex
        hexText = hex
    }

    private func apply(_ text: String) {
        let raw = text.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        guard raw.count == 6, UInt64(raw, radix: 16) != nil else { return }
        let hex = "#" + raw
        guard hex != model.colorFilterHex else { return }
        model.colorFilterGrayscale = false
        model.colorFilterHex = hex
        syncPicker(with: hex)
    }

    private func syncPicker(with hex: String) {
        if let hsv = Self.hsv(fromHex: hex) {
            hue = hsv.h; saturation = hsv.s; brightness = hsv.v
        }
    }

    static func hex(from color: Color) -> String {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return "#FF0000" }
        return String(format: "#%02X%02X%02X",
            Int((ns.redComponent * 255).rounded()), Int((ns.greenComponent * 255).rounded()), Int((ns.blueComponent * 255).rounded()))
    }

    static func hex(fromHSV h: Double, _ s: Double, _ v: Double) -> String {
        hex(from: Color(hue: h, saturation: s, brightness: v))
    }

    static func hsv(fromHex hex: String) -> (h: Double, s: Double, v: Double)? {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard raw.count == 6, let value = UInt64(raw, radix: 16) else { return nil }
        let ns = NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        guard let srgb = ns.usingColorSpace(.sRGB) else { return nil }
        // The optional-pointer getHue overload returns Void; sRGB colors always convert.
        let _ = srgb.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return (Double(h), Double(s), Double(v))
    }
}
