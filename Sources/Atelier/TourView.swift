import SwiftUI

/// First-run intro: three steps over a dimmed window, each card placed near
/// the thing it explains. Replays from the command palette.
struct TourView: View {
    let palette: Palette
    let done: () -> Void
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Step {
        let title: String
        let body: String
        let alignment: Alignment
        let padding: EdgeInsets
    }

    private static let steps: [Step] = [
        .init(title: "Collect everything",
              body: "Drop files and folders anywhere in this window, or use Import (top right). Files are copied into your library — the originals stay where they are.",
              alignment: .topTrailing,
              padding: EdgeInsets(top: 120, leading: 0, bottom: 0, trailing: 70)),
        .init(title: "Organize on autopilot",
              body: "New imports get labels, a description, and a category from your recognition engine — locally by default. Set the rules under Organize → Organization Settings.",
              alignment: .topLeading,
              padding: EdgeInsets(top: 220, leading: 290, bottom: 0, trailing: 0)),
        .init(title: "Find things fast",
              body: "Search matches highlight as you type. Tags and color swatches are clickable, the Color chip filters by palette, and ⌘K opens the command palette.",
              alignment: .center,
              padding: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)),
    ]

    private var current: Step { Self.steps[step] }

    var body: some View {
        ZStack(alignment: current.alignment) {
            Rectangle().fill(.black.opacity(0.55)).ignoresSafeArea()
                .onTapGesture(perform: advance)
                .accessibilityLabel("Continue tour")
            card
                .padding(current.padding)
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.96).combined(with: .opacity),
                    removal: .opacity))
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: step)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(current.title).font(.system(size: 19, weight: .regular, design: .serif)).foregroundStyle(palette.ink)
            Text(current.body).font(.system(size: 12)).foregroundStyle(palette.secondary).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    ForEach(0..<Self.steps.count, id: \.self) { index in
                        Circle().fill(index == step ? palette.accent : palette.line)
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityLabel("Step \(step + 1) of \(Self.steps.count)")
                Spacer()
                Button("Skip Intro", role: .cancel) { done() }
                    .buttonStyle(.link).font(.system(size: 11)).foregroundStyle(palette.secondary)
                Button(step == Self.steps.count - 1 ? "Get Started" : "Next") { advance() }
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
        .padding(22).frame(width: 330, alignment: .leading)
        .background(palette.elevated, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerPanel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerPanel, style: .continuous).stroke(palette.line))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
    }

    private func advance() {
        if step == Self.steps.count - 1 { done() } else { step += 1 }
    }
}
