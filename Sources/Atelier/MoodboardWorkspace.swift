import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AtelierCore

struct MoodboardWorkspace: View {
    @Bindable var model: LibraryModel
    @State private var boardID: UUID?
    @State private var selectedItem: UUID?
    @State private var canvasScale = 0.6
    @State private var exportError: String?
    @State private var confirmDelete = false
    @State private var newNoteID: UUID?
    private var boardIndex: Int? { model.moodboards.firstIndex { $0.id == boardID } }
    private var board: Moodboard? { boardIndex.map { model.moodboards[$0] } }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Board", selection: $boardID) {
                    Text("Choose a board").tag(Optional<UUID>.none)
                    ForEach(model.moodboards) { Text($0.name).tag(Optional($0.id)) }
                }.frame(width: 230)
                Button { createBoard() } label: {
                    Label("New board", systemImage: "plus")
                }
                if let board {
                    Divider().frame(height: 16)
                    TextField("Board name", text: Binding(get: { board.name }, set: { name in editBoard { $0.name = name } }))
                        .frame(width: 150).onSubmit { model.saveBoards() }
                    ColorPicker("Background", selection: Binding(
                        get: { Color(hex: board.backgroundHex ?? "#F5F2EB") },
                        set: { color in
                            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                            editBoard { $0.backgroundHex = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded())) }
                            model.saveBoards()
                        }), supportsOpacity: false)
                        .fixedSize()
                    Spacer()
                    Button { model.arrangeMoodboard(board.id) } label: {
                        Label("Arrange", systemImage: "square.grid.3x3")
                    }
                    .help("Rearrange all images and notes automatically")
                    Button {
                        let item = BoardItem(note: "", width: 220, height: 110)
                        newNoteID = item.id; add(item)
                    } label: {
                        Label("Add note", systemImage: "note.text")
                    }
                    Divider().frame(height: 16)
                    Menu {
                        Button("PNG…") { export(pdf: false) }
                        Button("PDF…") { export(pdf: true) }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                    Button { confirmDelete = true } label: {
                        Image(systemName: "trash")
                    }.help("Delete board")
                } else {
                    Spacer()
                }
            }.controlSize(.small)
            if let board {
                HStack {
                    Text("Drag images to move · selected items have move and resize handles · Arrange resets the layout").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Canvas zoom")
                    Slider(value: $canvasScale, in: 0.3...1).frame(width: 120)
                }.font(.caption)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        Color(hex: board.backgroundHex ?? "#F5F2EB")
                        if board.items.isEmpty {
                            Text("Drag images here from your library, or add a note")
                                .font(.system(size: 22, weight: .ultraLight))
                                .foregroundStyle(.black.opacity(0.25))
                                .frame(width: 1600, height: 1000).multilineTextAlignment(.center)
                        }
                        ForEach(board.items) { item in
                            BoardTile(model: model, item: item, text: noteBinding(item.id),
                                selected: selectedItem == item.id, autoFocus: newNoteID == item.id,
                                lightText: board.usesLightText, select: { selectedItem = item.id },
                                update: { updated in editBoard { value in
                                    if let i = value.items.firstIndex(where: { $0.id == updated.id }) { value.items[i] = updated }
                                } }, save: { model.saveBoards() })
                        }
                    }.frame(width: 1600, height: 1000).coordinateSpace(name: "moodboardCanvas").clipped()
                        .scaleEffect(canvasScale, anchor: .topLeading)
                        .frame(width: 1600 * canvasScale, height: 1000 * canvasScale, alignment: .topLeading)
                }.background(.black.opacity(0.1))
                // Clicking canvas or surround (anywhere a tile doesn't
                // consume the tap) drops the selection handles.
                .onTapGesture { selectedItem = nil }
                if let item = board.items.first(where: { $0.id == selectedItem }) {
                    HStack {
                        if item.assetID != nil {
                            TextField("Image caption", text: noteBinding(item.id))
                        } else {
                            Text("Edit this note directly on the board.").foregroundStyle(.secondary)
                            Spacer()
                        }
                        Button("Remove from board") {
                            editBoard { $0.items.removeAll { $0.id == item.id } }
                            selectedItem = nil; model.saveBoards()
                        }
                    }.controlSize(.small)
                }
            } else {
                ContentUnavailableView("Build a moodboard", systemImage: "rectangle.3.group", description: Text("Right-click an image card, stack, or folder in the library and choose Add to moodboard. Images arrange themselves on the canvas."))
            }
            if let exportError { Text(exportError).foregroundStyle(.red).font(.caption) }
        }.padding(16)
        .alert("Delete this moodboard?", isPresented: $confirmDelete) {
            Button("Delete board", role: .destructive) {
                model.moodboards.removeAll { $0.id == boardID }
                boardID = model.moodboards.first?.id; model.saveBoards()
            }
            Button("Cancel", role: .cancel) { }
        } message: { Text("This removes the board layout and notes. Images stay in your library.") }
        .onAppear {
            boardID = model.moodboards.first(where: { $0.id == model.activeMoodboardID })?.id ?? model.moodboards.first?.id
        }
        .onChange(of: boardID) { _, id in
            selectedItem = nil; model.activeMoodboardID = id
            model.saveBoards()
        }
        .onDisappear { model.saveBoards() }
    }

    private func noteBinding(_ id: UUID) -> Binding<String> {
        Binding(get: {
            board?.items.first(where: { $0.id == id })?.note ?? ""
        }, set: { text in
            editBoard { value in
                if let i = value.items.firstIndex(where: { $0.id == id }) { value.items[i].note = text }
            }
            model.saveBoards()
        })
    }

    private func editBoard(_ edit: (inout Moodboard) -> Void) {
        guard let i = boardIndex else { return }; edit(&model.moodboards[i])
    }
    private func createBoard() {
        let board = Moodboard(name: "Moodboard \(model.moodboards.count + 1)")
        model.moodboards.append(board); boardID = board.id; model.saveBoards()
    }
    private func add(_ new: BoardItem) {
        let item = new
        editBoard { $0.items.append(item) }; selectedItem = item.id
        model.saveBoards()
    }
    private func export(pdf: Bool) {
        guard let board else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [pdf ? .pdf : .png]
        panel.nameFieldStringValue = board.name + (pdf ? ".pdf" : ".png")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try BoardExporter.write(board, assets: model.assets, repository: model.repository, to: url, pdf: pdf); exportError = nil }
            catch { exportError = error.localizedDescription }
        }
    }
}

private struct BoardTile: View {
    let model: LibraryModel
    let item: BoardItem
    @Binding var text: String
    let selected: Bool
    let autoFocus: Bool
    let lightText: Bool
    let select: () -> Void
    let update: (BoardItem) -> Void
    let save: () -> Void
    @State private var moveStart: BoardItem?
    @State private var resizeStart: BoardItem?
    @FocusState private var editing: Bool
    private var asset: Asset? { model.assets.first { $0.id == item.assetID } }

    var body: some View {
        Group {
            if let asset {
                ThumbnailView(asset: asset, repository: model.repository, revision: model.thumbnailRevision)
                    .overlay(alignment: .bottom) {
                        if !text.isEmpty {
                            Text(text).font(.system(size: 13)).foregroundStyle(.white)
                                .padding(8).frame(maxWidth: .infinity).background(.black.opacity(0.65))
                        }
                    }
                    .contentShape(Rectangle()).onTapGesture(perform: select)
                    .gesture(moveGesture)
            } else if item.assetID == nil {
                TextField("Write a note…", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 18, design: .serif))
                    .foregroundStyle(lightText ? Color.white : Color.black)
                    .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .focused($editing)
                    .onChange(of: editing) { _, value in if value { select() } }
                    .task { if autoFocus { editing = true } }
            } else {
                Text("Image removed from library").foregroundStyle(lightText ? .white : .black)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).onTapGesture(perform: select)
            }
        }
        .frame(width: item.width, height: item.height).clipped()
        .overlay(Rectangle().stroke(selected ? Color.accentColor : .clear, lineWidth: 2).allowsHitTesting(false))
        .overlay(alignment: .topLeading) {
            if selected {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 12)).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                    .offset(x: -8, y: -8).gesture(moveGesture).help("Move item")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if selected {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 12)).padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField, style: .continuous))
                    .offset(x: 8, y: 8).gesture(resizeGesture).help(item.assetID == nil ? "Resize text box" : "Resize image · keeps proportions")
            }
        }
        .position(x: item.x + item.width / 2, y: item.y + item.height / 2)
    }
    private var moveGesture: some Gesture {
        DragGesture(coordinateSpace: .named("moodboardCanvas"))
            .onChanged { value in
                select(); if moveStart == nil { moveStart = item }
                guard var next = moveStart else { return }
                next.move(x: next.x + value.translation.width, y: next.y + value.translation.height)
                update(next)
            }.onEnded { _ in moveStart = nil; save() }
    }
    private var resizeGesture: some Gesture {
        DragGesture(coordinateSpace: .named("moodboardCanvas"))
            .onChanged { value in
                if resizeStart == nil { resizeStart = item }
                guard var next = resizeStart else { return }
                next.resize(width: next.width + value.translation.width, height: next.height + value.translation.height)
                update(next)
            }.onEnded { _ in resizeStart = nil; save() }
    }

}
