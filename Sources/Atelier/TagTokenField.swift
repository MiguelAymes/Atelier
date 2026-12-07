import SwiftUI

/// Wrapping chip layout for token rows (macOS 13 Layout protocol; the
/// built-in grids can't lay out an inline trailing field correctly).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Tag suggestions and paste parsing share the same case/diacritic rules.
enum TagEditing {
    static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
    static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(folded($0)).inserted }
    }
    static func suggestions(for draft: String, from library: [String], excluding tags: [String]) -> [String] {
        let query = folded(draft.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return [] }
        let existing = Set(tags.map(folded))
        return Array(unique(library).filter { !existing.contains(folded($0)) && folded($0).contains(query) }
            .sorted { a, b in
                let ap = folded(a).hasPrefix(query), bp = folded(b).hasPrefix(query)
                return ap != bp ? ap : a.localizedStandardCompare(b) == .orderedAscending
            }.prefix(5))
    }
}

struct TagTokenField: View {
    @Binding var tags: [String]
    var suggestions: [String] = []
    var onFilter: (String) -> Void
    @Environment(\.palette) private var palette
    @State private var draft = ""
    @State private var highlighted = -1
    @State private var hideSuggestions = false
    @FocusState private var focused: Bool
    private var matches: [String] { TagEditing.suggestions(for: draft, from: suggestions, excluding: tags) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            FlowLayout(spacing: 6) {
                ForEach(tags, id: \.self) { tag in token(tag) }
                TextField("Add a tag", text: $draft)
                    .textFieldStyle(.plain).font(.panelBody)
                    .frame(minWidth: 110, alignment: .leading).focused($focused)
                    .onSubmit {
                        if focused, !hideSuggestions, matches.indices.contains(highlighted) { commit(matches[highlighted]) }
                        else { commit(draft) }
                    }
                    .onKeyPress(.downArrow) {
                        guard !matches.isEmpty else { return .ignored }
                        hideSuggestions = false; highlighted = min(matches.count - 1, highlighted + 1); return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard !matches.isEmpty else { return .ignored }
                        highlighted = max(-1, highlighted - 1); return .handled
                    }
                    .onKeyPress(.escape) { hideSuggestions = true; return .handled }
                    .onKeyPress(.delete) {
                        guard draft.isEmpty, let last = tags.last else { return .ignored }
                        tags.removeLast(); draft = last; return .handled
                    }
                    .onChange(of: draft) { _, value in
                        highlighted = -1; hideSuggestions = false
                        let parts = value.components(separatedBy: CharacterSet(charactersIn: ",;\n\r"))
                        guard parts.count > 1 else { return }
                        tags = TagEditing.unique(tags + parts.dropLast())
                        draft = parts.last ?? ""
                    }
            }
            .padding(10)
            .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
            .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField).stroke(focused ? palette.accent : palette.line))
            if focused, !hideSuggestions, !matches.isEmpty {
                VStack(spacing: 1) {
                    ForEach(Array(matches.enumerated()), id: \.element) { index, match in
                        Button { commit(match) } label: {
                            HStack { Image(systemName: "number"); Text(match).lineLimit(1); Spacer(); if index == highlighted { Image(systemName: "return") } }
                                .font(.panelBody).foregroundStyle(palette.ink).padding(7)
                                .background(index == highlighted ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 4))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Add tag \(match)")
                            .onHover { if $0, highlighted != index { highlighted = index } }
                    }
                }.padding(4).background(palette.canvas, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func commit(_ value: String) {
        tags = TagEditing.unique(tags + [value])
        draft = ""; highlighted = -1; focused = true
    }

    private func token(_ tag: String) -> some View {
        HStack(spacing: 6) {
            Button { onFilter(tag) } label: { Text(tag).font(.panelFootnote).lineLimit(1) }
                .buttonStyle(PressScale()).foregroundStyle(palette.ink).help("Show assets tagged “\(tag)”")
            Button { tags.removeAll { $0 == tag } } label: {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(PressScale()).foregroundStyle(palette.secondary)
            .frame(width: 14, height: 14).contentShape(Rectangle())
            .accessibilityLabel("Remove tag \(tag)")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(palette.selected.opacity(0.6), in: Capsule())
    }
}
