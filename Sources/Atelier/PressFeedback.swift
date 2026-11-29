import SwiftUI

/// Press feedback for small controls (chips, pills, icon buttons, swatches):
/// a 3% scale landing in ~150 ms, per the app-design motion laws. Rows and
/// full-width navigation keep their highlight-based feedback instead —
/// scaling a row reads wrong.
struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.15, bounce: 0), value: configuration.isPressed)
    }
}
