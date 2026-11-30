import SwiftUI

/// Drag the content downward to dismiss it: follows the pointer 1:1,
/// springs back under the threshold, and a flick commits. Simultaneous so
/// media controls inside still receive their own events. Takes an explicit
/// action because the previews now live in overlays, not presentations,
/// where the environment dismiss does nothing.
struct DragToDismiss: ViewModifier {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: offset)
            .simultaneousGesture(DragGesture(minimumDistance: 25)
                .onChanged { value in
                    guard value.translation.height > 0 else { return }
                    offset = value.translation.height
                }
                .onEnded { value in
                    if value.translation.height > 140 || value.predictedEndTranslation.height > 380 {
                        action()
                    } else {
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.15)) {
                            offset = 0
                        }
                    }
                })
    }
}

extension View {
    func dragToDismiss(_ action: @escaping () -> Void) -> some View { modifier(DragToDismiss(action: action)) }
}
