import SwiftUI
import AppKit

/// Compact desktop selection: reveal options in a popover, apply the value
/// immediately, and dismiss on selection. Keyboard navigation never waits
/// for the visual feedback to finish.
struct CompactSelect<Option: Hashable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    var searchable = true
    var symbol: String? = nil
    let label: (Option) -> String
    @State private var presented = false
    @Environment(\.palette) private var palette

    var body: some View {
        Button { presented.toggle() } label: {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol) }
                else { Text(label(selection)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.panelBody).foregroundStyle(palette.ink)
            .padding(.horizontal, 10).frame(height: 28)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField).stroke(palette.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title).accessibilityValue(label(selection))
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            SelectOptions(title: title, selection: selection, options: options, searchable: searchable, label: label) { option in
                selection = option
                presented = false
            }
        }
    }
}

struct SelectOptions<Option: Hashable>: View {
    let title: String
    let selection: Option?
    let options: [Option]
    var searchable = true
    var enabled: (Option) -> Bool = { _ in true }
    var section: (Option) -> String? = { _ in nil }
    let label: (Option) -> String
    let choose: (Option) -> Void
    @State private var query = ""
    @State private var highlighted: Option?
    private enum Focus { case search, options }
    @FocusState private var focus: Focus?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    private var matches: [Option] { options.filter { query.isEmpty || label($0).localizedStandardContains(query) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.panelEyebrow).foregroundStyle(palette.secondary)
            if searchable {
                TextField("Find an option…", text: $query)
                    .textFieldStyle(.plain).font(.panelBody).focused($focus, equals: .search)
                    .padding(8).background(palette.sidebar, in: RoundedRectangle(cornerRadius: 5))
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .onSubmit { chooseHighlighted() }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(matches, id: \.self) { option in
                            if let heading = section(option) {
                                Text(heading).font(.panelEyebrow).foregroundStyle(palette.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.horizontal, 9)
                            }
                            Button { choose(option) } label: {
                                HStack {
                                    Text(label(option)).lineLimit(2)
                                    Spacer()
                                    Image(systemName: "checkmark").opacity(option == selection ? 1 : 0)
                                }
                                .font(.panelBody).foregroundStyle(palette.ink)
                                .padding(.horizontal, 9).padding(.vertical, 8)
                                .background(option == highlighted ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(option).disabled(!enabled(option))
                            .opacity(enabled(option) ? 1 : 0.4)
                            .onHover { hovering in
                                if hovering, enabled(option), highlighted != option { highlighted = option }
                            }
                            .accessibilityAddTraits(option == selection ? .isSelected : [])
                        }
                        if matches.isEmpty { Text("No matching options").font(.panelBody).foregroundStyle(palette.secondary).padding(10) }
                    }
                }.frame(maxHeight: 260)
                .onChange(of: highlighted) { _, value in if let value { proxy.scrollTo(value) } }
            }
        }
        .focusable(!searchable).focused($focus, equals: .options).focusEffectDisabled()
        .onKeyPress(.downArrow) { guard !searchable else { return .ignored }; step(1); return .handled }
        .onKeyPress(.upArrow) { guard !searchable else { return .ignored }; step(-1); return .handled }
        .onKeyPress(.return) { guard !searchable else { return .ignored }; chooseHighlighted(); return .handled }
        .padding(12).frame(width: 240)
        .background(palette.elevated)
        .onAppear { highlighted = selection ?? matches.first(where: enabled); focus = searchable ? .search : .options }
        .onChange(of: query) { _, _ in highlighted = matches.first }
        .onExitCommand { dismiss() }
    }

    private func chooseHighlighted() {
        if let option = highlighted ?? matches.first(where: enabled), enabled(option) { choose(option) }
    }

    private func step(_ delta: Int) {
        let available = matches.filter(enabled)
        guard !available.isEmpty else { return }
        let current = highlighted.flatMap { available.firstIndex(of: $0) } ?? (delta > 0 ? -1 : available.count)
        highlighted = available[min(available.count - 1, max(0, current + delta))]
    }

}

enum ActivityState: Equatable {
    case idle, working, success, failure

    var accessibilityDescription: String {
        switch self {
        case .idle: "Ready"
        case .working: "Working"
        case .success: "Completed"
        case .failure: "Failed"
        }
    }
}

struct StatusIndicator: View {
    let state: ActivityState
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Group {
            switch state {
            case .idle: Image(systemName: "circle.dotted")
            case .working: ProgressView().controlSize(.mini)
            case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
            case .failure: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            }
        }
        .font(.system(size: 12)).frame(width: 15, height: 15)
        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: state)
        .accessibilityLabel(state.accessibilityDescription)
    }
}

struct OperationButtonLabel: View {
    let title: String
    let symbol: String
    let state: ActivityState
    var body: some View {
        HStack(spacing: 7) {
            if state == .idle { Image(systemName: symbol) }
            else { StatusIndicator(state: state) }
            Text(title)
        }
    }
}

/// The drag previews locally. Only release persists a rating; clicks and
/// accessibility actions remain discrete, and the number keys still work.
struct RatingControl: View {
    let rating: Int
    let commit: (Int) -> Void
    @State private var preview: Int?
    @Environment(\.palette) private var palette
    private let starWidth: CGFloat = 26
    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                RatingStar(star: star, filled: star <= (preview ?? rating), selected: star == rating,
                           width: starWidth) { commit(rating == star ? 0 : star) }
            }
        }
        .gesture(DragGesture(minimumDistance: 5)
            .onChanged { preview = Self.value(at: $0.location.x, starWidth: starWidth) }
            .onEnded { value in
                defer { preview = nil }
                guard value.location.y >= -20, value.location.y <= 48,
                      value.location.x >= -20, value.location.x <= starWidth * 5 + 20 else { return }
                commit(Self.value(at: value.location.x, starWidth: starWidth))
            })
        .onDisappear { preview = nil }
    }

    nonisolated static func value(at x: CGFloat, starWidth: CGFloat = 26) -> Int {
        max(1, min(5, Int(floor(x / starWidth)) + 1))
    }
}

/// Each star owns hover state so moving across the rating never publishes
/// an edit or invalidates the inspector. Only the glyph scales; targets stay fixed.
private struct RatingStar: View {
    let star: Int
    let filled: Bool
    let selected: Bool
    let width: CGFloat
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            Image(systemName: filled ? "star.fill" : "star")
                .font(.system(size: 13))
                .foregroundStyle(filled ? palette.accent : palette.secondary)
                .scaleEffect(hovered && !reduceMotion ? 1.16 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                .frame(width: width, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .onHover { hovered = $0 }
        .accessibilityLabel("\(star) \(star == 1 ? "star" : "stars")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("Rate \(star) · click the current rating to clear")
    }
}

struct PaletteSwatch: View {
    let hex: String
    let selected: Bool
    var size: CGFloat = 22
    let action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private var checkColor: Color {
        let color = NSColor(Color(hex: hex)).usingColorSpace(.sRGB) ?? .white
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent > 0.55 ? .black : .white
    }
    var body: some View {
        Button(action: action) {
            Circle().fill(Color(hex: hex))
                .overlay(Circle().strokeBorder(palette.line, lineWidth: 1))
                .overlay {
                    if selected { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(checkColor) }
                }
                .scaleEffect(hovered && !reduceMotion ? 1.12 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? palette.accent : .clear, lineWidth: 1.5))
                .frame(width: size + 6, height: size + 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
        .overlay(alignment: .top) {
            if hovered {
                Text(hex.uppercased()).font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(palette.ink).padding(.horizontal, 5).padding(.vertical, 3)
                    .background(palette.elevated, in: RoundedRectangle(cornerRadius: 4))
                    .fixedSize().offset(y: -24).allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: selected)
        .onHover { hovered = $0 }
        .help("\(hex.uppercased()) · find images with this color")
        .accessibilityLabel("Filter by color \(hex)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SidebarSectionHeader: View {
    let title: String
    @Binding var expanded: Bool
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 8)
                    .animation(SidebarFold.motion(reduceMotion: reduceMotion), value: expanded)
                Text(title).font(.panelEyebrow).tracking(1)
            }.foregroundStyle(palette.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(title.lowercased())")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }
}


/// The same clock drives the chevron, body reveal, and neighbouring sections.
/// AppStorage changes do not reliably carry a withAnimation transaction, so
/// each layout seam observes the persisted value explicitly.
enum SidebarFold {
    static func motion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.24)
    }
}

private struct SidebarSectionExpandedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var sidebarSectionExpanded: Bool {
        get { self[SidebarSectionExpandedKey.self] }
        set { self[SidebarSectionExpandedKey.self] = newValue }
    }
}

struct FoldingSection<Content: View>: View {
    let expanded: Bool
    let motion: Animation?
    @ViewBuilder var content: Content
    var body: some View {
        FoldRevealLayout(expansion: expanded ? 1 : 0) {
            VStack(alignment: .leading, spacing: 4) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(expanded ? 1 : 0)
        }
        .clipped()
        .allowsHitTesting(expanded)
        .accessibilityHidden(!expanded)
        .environment(\.sidebarSectionExpanded, expanded)
        .animation(motion, value: expanded)
    }
}

/// Explicitly animate the amount of layout space the section occupies.
/// Children keep their natural size while the viewport reveals them, so
/// text never squeezes and siblings follow the same interpolated height.
struct FoldRevealLayout: Layout {
    var expansion: CGFloat
    var animatableData: CGFloat {
        get { expansion }
        set { expansion = newValue }
    }
    struct Cache {
        var width: CGFloat?
        var naturalSize: CGSize?
    }
    func makeCache(subviews: Subviews) -> Cache { Cache() }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let size = measure(width: proposal.width, subviews: subviews, cache: &cache)
        return CGSize(width: size.width, height: size.height * max(0, min(1, expansion)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let size = measure(width: bounds.width, subviews: subviews, cache: &cache)
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: size.height))
    }
    private func measure(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> CGSize {
        if cache.width == width, let size = cache.naturalSize { return size }
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
        cache.width = width; cache.naturalSize = size
        return size
    }
}
