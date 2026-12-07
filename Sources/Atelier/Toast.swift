import SwiftUI

/// One queued toast: a short message with an optional action (Undo).
/// Auto-dismisses; the presenter replaces any showing toast.
struct ToastMessage: Identifiable {
    let id = UUID()
    let createdAt = Date()
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
}

/// A quiet bottom toast in the app's own register — no glass, no bounce.
/// Elevation is the only shadow in the app, so it reads as floating chrome.
struct ToastView: View {
    let toast: ToastMessage
    let palette: Palette
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(toast.text).font(.system(size: 11)).foregroundStyle(palette.ink).lineLimit(2)
            if let actionTitle = toast.actionTitle {
                TimelineView(.periodic(from: toast.createdAt, by: 0.25)) { context in
                    Circle().trim(from: 0, to: max(0, 1 - context.date.timeIntervalSince(toast.createdAt) / 8))
                        .stroke(palette.accent.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 12, height: 12)
                }.accessibilityHidden(true)
                Button(actionTitle) { dismiss(); toast.action?() }
                    .buttonStyle(PressScale())
                    .help(actionTitle == "Undo" ? "Undo this library action · ⌥⌘Z" : actionTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(PressScale())
            .foregroundStyle(palette.secondary)
            .frame(width: 18, height: 18).contentShape(Rectangle())
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(palette.elevated, in: Capsule())
        .overlay(Capsule().stroke(palette.line))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        .padding(.bottom, 14)
    }
}
