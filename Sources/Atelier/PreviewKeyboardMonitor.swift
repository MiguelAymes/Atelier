import AppKit
import SwiftUI

/// Arrow keys reach the preview even when its WebKit or video surface owns
/// keyboard focus. The monitor exists only while a floating preview is shown.
struct PreviewKeyboardMonitor: NSViewRepresentable {
    let model: LibraryModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(for: view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.model = model
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor final class Coordinator {
        var model: LibraryModel
        private var monitor: Any?

        init(model: LibraryModel) { self.model = model }

        func install(for view: NSView) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let self, let window = view?.window, event.window === window else { return event }
                guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                switch event.keyCode {
                case 123, 126: self.model.previewNeighbor(-1) // left, up
                case 124, 125: self.model.previewNeighbor(1)  // right, down
                default: return event
                }
                return nil
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
