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

/// Token editor for tags. Type and press Return to add; typing a comma
/// commits the token as you go; ✕ removes one. Tapping a token filters the
/// library by that tag. Syncs the whole array on every change.
struct TagTokenField: View {
    @Binding var tags: [String]
    var onFilter: (String) -> Void
    @Environment(\.palette) private var palette
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                token(tag)
            }
            TextField("Add a tag", text: $draft)
                .textFieldStyle(.plain).font(.panelBody)
                .frame(minWidth: 110, alignment: .leading)
                .focused($focused)
                .onSubmit { commitDraft() }
                .onChange(of: draft) { _, value in
                    // A comma commits the token mid-typing, like every token field.
                    if let comma = value.firstIndex(of: ",") {
                        draft = String(value[..<comma])
                        commitDraft()
                        if value.index(after: comma) < value.endIndex {
                            draft = String(value[value.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                        }
                    }
                }
        }
        .padding(10)
        .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous).stroke(palette.line))
        .onTapGesture { focused = true }
    }

    private func token(_ tag: String) -> some View {
        HStack(spacing: 6) {
            Button { onFilter(tag) } label: {
                Text(tag).font(.panelFootnote).lineLimit(1)
            }
            .buttonStyle(PressScale())
            .foregroundStyle(palette.ink)
            .help("Show assets tagged “\(tag)”")
            Button { tags.removeAll { $0 == tag } } label: {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(PressScale())
            .foregroundStyle(palette.secondary)
            .frame(width: 14, height: 14).contentShape(Rectangle())
            .accessibilityLabel("Remove tag \(tag)")
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(palette.selected.opacity(0.6), in: Capsule())
    }

    private func commitDraft() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !value.isEmpty, !tags.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) else { return }
        tags.append(value)
    }
}
