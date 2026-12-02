import SwiftUI
import AtelierCore

/// ⌘K quick command palette: fuzzy-searchable navigation and actions over
/// the library. Enter runs, arrows move, Esc or an outside click closes.
struct CommandPalette: View {
    @Bindable var model: LibraryModel
    let palette: Palette
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var fieldFocused: Bool

    private struct Command: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let symbol: String
        let action: () -> Void
    }

    private var commands: [Command] {
        var list: [Command] = [
            .init(title: "All assets", subtitle: "Library", symbol: "square.grid.2x2") { model.navigate(.all) },
            .init(title: "Favorites", subtitle: "Library", symbol: "heart") { model.navigate(.favorites) },
            .init(title: "Recently added", subtitle: "Library", symbol: "clock") { model.navigate(.recent) },
            .init(title: "Untagged", subtitle: "Library", symbol: "tag.slash") { model.navigate(.untagged) },
            .init(title: "Trash", subtitle: "Library", symbol: "trash") { model.navigate(.trash) },
            .init(title: "Import Files…", subtitle: "Action", symbol: "square.and.arrow.down") { model.chooseImport() },
            .init(title: "Organization Settings…", subtitle: "Action", symbol: "slider.horizontal.3") { model.presentAutomationSettings = true },
            .init(title: "Organize Unprocessed Assets", subtitle: "Action", symbol: "sparkles") { model.organize(ids: model.unorganizedIDs) },
            .init(title: "Toggle Inspector", subtitle: "Action", symbol: "sidebar.right") { model.showInspector.toggle() },
            .init(title: "Theme: Light", subtitle: "Appearance", symbol: "sun.max") { model.applyTheme("light") },
            .init(title: "Theme: Dark", subtitle: "Appearance", symbol: "moon") { model.applyTheme("dark") },
            .init(title: "Theme: System", subtitle: "Appearance", symbol: "circle.lefthalf.filled") { model.applyTheme("system") },
            .init(title: "Show Intro Tour", subtitle: "Action", symbol: "questionmark.circle") { model.presentTour = true },
        ]
        for category in model.categories where category != "Uncategorized" {
            list.append(.init(title: category, subtitle: "Category", symbol: "rectangle.stack") { model.navigate(.category(category)) })
        }
        for folder in model.folders {
            list.append(.init(title: folder.name, subtitle: "Folder", symbol: "folder") { model.navigate(.folder(folder.id)) })
        }
        for tag in model.tags {
            list.append(.init(title: tag, subtitle: "Tag", symbol: "number") { model.navigate(.tag(tag)) })
        }
        return list
    }

    private var matches: [Command] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return commands }
        return commands.filter { command in
            let text = (command.title + " " + command.subtitle).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(palette.secondary)
                TextField("Search commands, categories, folders, tags…", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 14))
                    .foregroundStyle(palette.ink)
                    .tint(palette.accent)
                    .focused($fieldFocused)
                    .onExitCommand { model.presentCommandPalette = false }
                    .onSubmit { run(matches.indices.contains(selection) ? matches[selection] : matches.first) }
                Text("esc").font(.panelCount).foregroundStyle(palette.secondary)
            }
            .padding(14)
            Rectangle().fill(palette.line).frame(height: 1)
            if matches.isEmpty {
                Text("No matching commands").font(.system(size: 11)).foregroundStyle(palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 22)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, command in
                            row(command, selected: index == selection)
                                .contentShape(Rectangle())
                                .onTapGesture { run(command) }
                                .onHover { if $0 { selection = index } }
                        }
                    }
                    .padding(7)
                }
                .frame(maxHeight: 400)
            }
        }
        .frame(width: 540)
        .background(palette.elevated, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerPanel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: PanelMetrics.cornerPanel, style: .continuous).stroke(palette.line))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 10)
        .onAppear { fieldFocused = true }
        .onExitCommand { model.presentCommandPalette = false }
        .onKeyPress(.escape) { model.presentCommandPalette = false; return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    private func row(_ command: Command, selected isSelected: Bool) -> some View {
        HStack(spacing: 11) {
            Image(systemName: command.symbol).font(.system(size: 12)).frame(width: 16)
                .foregroundStyle(palette.secondary)
            Text(command.title).font(.system(size: 12)).foregroundStyle(palette.ink).lineLimit(1)
            Spacer()
            Text(command.subtitle).font(.panelFootnote).foregroundStyle(palette.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(isSelected ? palette.selected.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
    }

    private func move(_ delta: Int) {
        guard !matches.isEmpty else { return }
        selection = min(max(selection + delta, 0), matches.count - 1)
    }

    private func run(_ command: Command?) {
        guard let command else { return }
        model.presentCommandPalette = false
        command.action()
    }
}
