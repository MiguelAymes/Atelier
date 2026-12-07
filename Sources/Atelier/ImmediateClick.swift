import AppKit
import SwiftUI

/// A single-click recognizer never waits to rule out a double click. AppKit
/// already counts the mouse sequence; read that count without intercepting
/// events or changing normal button, drag, context-menu, or keyboard handling.
struct ImmediateClick: ViewModifier {
    var select: () -> Void = {}
    let doubleClick: () -> Void
    @State private var sequence = MouseClickSequence()

    func body(content: Content) -> some View {
        content
            .background(MouseClickSequenceReader(sequence: sequence).allowsHitTesting(false))
            .onTapGesture {
                if sequence.count == 2 { doubleClick() }
                else { select() }
            }
    }
}

@MainActor final class MouseClickSequence {
    var count = 1
}

private struct MouseClickSequenceReader: NSViewRepresentable {
    let sequence: MouseClickSequence

    func makeCoordinator() -> Coordinator { Coordinator(sequence: sequence) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(for: view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor final class Coordinator {
        let sequence: MouseClickSequence
        private var monitor: Any?

        init(sequence: MouseClickSequence) { self.sequence = sequence }

        func install(for view: NSView) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self, weak view] event in
                guard let self, let view, let window = view.window,
                      event.window === window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)) else { return event }
                self.sequence.count = event.clickCount
                return event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
