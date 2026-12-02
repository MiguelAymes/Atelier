import SwiftUI
import AtelierCore

struct SourceDetailsView: View {
    let model: LibraryModel
    let asset: Asset
    @State private var page: String
    @State private var image: String
    @State private var creator: String
    @State private var usage: String
    @State private var saved = false
    @State private var expanded = false

    init(model: LibraryModel, asset: Asset) {
        self.model = model; self.asset = asset
        _page = State(initialValue: asset.sourcePageURL ?? "")
        _image = State(initialValue: asset.sourceImageURL ?? "")
        _creator = State(initialValue: asset.creator ?? "")
        _usage = State(initialValue: asset.usageNotes ?? "")
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Source webpage URL", text: $page).inspectorField()
                TextField("Original image URL", text: $image).inspectorField()
                TextField("Creator / photographer", text: $creator).inspectorField()
                TextField("License, permission, or usage notes", text: $usage, axis: .vertical).lineLimit(2...5).inspectorField()
                HStack {
                    Button(saved ? "Saved" : "Save source details") { save(); saved = true }
                    if let url = webURL(page.isEmpty ? image : page) { Link("Open source", destination: url) }
                }.font(.panelFootnote)
                Text("Image links are recorded when supplied by the browser. Add the page and credit when a drag contains pixels only. Usage notes record what you know; they do not grant permission.")
                    .font(.panelFootnote).foregroundStyle(.secondary)
            }.padding(.top, 8)
        } label: {
            EyebrowLabel("SOURCE & USAGE")
        }
        .font(.panelBody)
        .textFieldStyle(.plain)
        .onChange(of: [page, image, creator, usage]) { _, _ in saved = false }
        .onDisappear { save() }
    }

    private func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    private func save() {
        guard let current = model.assets.first(where: { $0.id == asset.id }) else { return }
        let values = [page, image, creator, usage].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard values != [current.sourcePageURL ?? "", current.sourceImageURL ?? "", current.creator ?? "", current.usageNotes ?? ""] else { return }
        model.mutate(asset.id) {
            $0.sourcePageURL = values[0].isEmpty ? nil : values[0]
            $0.sourceImageURL = values[1].isEmpty ? nil : values[1]
            $0.creator = values[2].isEmpty ? nil : values[2]
            $0.usageNotes = values[3].isEmpty ? nil : values[3]
        }
    }
}
