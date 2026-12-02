import SwiftUI
import AtelierCore

struct MoodboardCreationRequest: Identifiable {
    let id = UUID()
    let imageIDs: [UUID]
    let name: String
}

struct MoodboardCreationView: View {
    let model: LibraryModel
    let request: MoodboardCreationRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var name: String

    init(model: LibraryModel, request: MoodboardCreationRequest) {
        self.model = model; self.request = request
        _name = State(initialValue: request.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New moodboard").font(.title2)
            Text("\(request.imageIDs.count) images will be arranged automatically.").foregroundStyle(.secondary)
            TextField("Moodboard name", text: $name)
                .textFieldStyle(.plain).inspectorField(fill: palette.sidebar)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create & add") {
                    let board = Moodboard(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
                    model.moodboards.append(board)
                    model.addToMoodboard(request.imageIDs, boardID: board.id)
                    dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || request.imageIDs.isEmpty)
            }
        }.padding(24).frame(width: 420)
    }
}
