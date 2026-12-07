import SwiftUI

/// Press feedback for small controls (chips, pills, icon buttons, swatches):
/// a 3% scale plus a short opacity dip, releasing in 100 ms; press-down is immediate. The scale alone
/// is imperceptible under fast mouse clicks — the opacity flash is what
/// carries it on a pointer UI. Rows and full-width navigation keep their
/// highlight-based feedback instead; scaling a row reads wrong.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
