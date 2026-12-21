import SwiftUI

/// Panel design tokens: the type ramp, layout metrics, and the shared field
/// treatment used by the inspector and sidebars. Hierarchy lives here so it
/// is encoded once, not re-litigated per view.
/// Uses Apple's system fonts throughout, with system serif display headings.
/// Reading text stays at 10 pt or above; larger reading styles stay larger.
/// Small control glyphs and the compact A–Z navigation index are exceptions.
extension Font {
    /// Section headers in panels: 10 pt semibold, tracked caps.
    static let panelEyebrow = Font.system(size: 10, weight: .semibold)
    /// Hints and captions under controls. The smallest size in the app.
    static let panelFootnote = Font.system(size: 10)
    /// Body copy and editable fields inside panels.
    static let panelBody = Font.system(size: 11)
    /// The serif display moment: asset names in the inspector.
    static let panelDisplay = Font.system(size: 19, weight: .regular, design: .serif)
    /// Counts, badges, and filename metadata.
    static let panelCount = Font.system(size: 10, design: .monospaced)
}

/// Layout metrics shared by the flanking panels.
enum PanelMetrics {
    /// Horizontal margin for panel content, matching the sidebar's.
    static let margin: CGFloat = 14
    /// Corner radii: fields/thumbs, cards, floating panels. Every rounded
    /// rectangle in a panel derives from one of these.
    static let cornerField: CGFloat = 6
    static let cornerCard: CGFloat = 10
    static let cornerPanel: CGFloat = 12
    /// Top inset for a flank column's first baseline. Matches the center
    /// header's `.padding(.top, 46)` in LibraryView; update both together.
    static let headerInset: CGFloat = 46
}

/// The one text-field treatment for panel inputs — the search field's
/// recipe, shared: surface-opposite fill, hairline border, continuous
/// corners. The default fill is `palette.canvas` (for sidebar-toned
/// panels); canvas-backed surfaces pass their opposite explicitly.
struct InspectorField: ViewModifier {
    var fill: Color?
    @Environment(\.palette) private var palette

    init(fill: Color? = nil) { self.fill = fill }

    func body(content: Content) -> some View {
        content
            .padding(10)
            .background(fill ?? palette.canvas, in: InspectorField.shape)
            .overlay(InspectorField.shape.stroke(palette.line))
    }
}

extension InspectorField {
    fileprivate static let shape = RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous)
}

extension View {
    func inspectorField(fill: Color? = nil) -> some View { modifier(InspectorField(fill: fill)) }
}

/// Pointer affordance for small borderless controls: a soft wash behind the
/// cursor. Press feedback stays PressScale's job — this only acknowledges
/// that the control noticed the mouse, which a pointer UI needs.
struct HoverWash: ViewModifier {
    @State private var hovering = false
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .background(hovering ? palette.line : Color.clear,
                        in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}

extension View {
    func hoverWash() -> some View { modifier(HoverWash()) }
}
