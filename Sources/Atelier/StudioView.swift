import SwiftUI
import AtelierCore

struct StudioView: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Studio").font(.title2)
                Picker("Workspace", selection: $model.studioTab) {
                    ForEach(StudioTab.allCases) { tab in Text(tab.rawValue).tag(tab) }
                }.pickerStyle(.segmented).frame(width: 440)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider()
            Group {
                switch model.studioTab {
                case .compare: CompareWorkspace(model: model)
                case .cull: CullingWorkspace(model: model)
                case .boards: MoodboardWorkspace(model: model)
                case .duplicates: SimilarityWorkspace(model: model)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(minWidth: 980, idealWidth: 1120, minHeight: 680, idealHeight: 780)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast, palette: Palette(settings: model.appearance, systemDark: model.systemIsDark)) { model.toast = nil }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.exportMessage.isEmpty, model.exportState != .idle {
                HStack {
                    StatusIndicator(state: model.exportState)
                    Text(model.exportMessage).font(.panelBody).lineLimit(1)
                    if model.exportState == .failure, let retry = model.retryExport { Button("Retry", action: retry).buttonStyle(PressScale()) }
                    Spacer()
                }.padding(10)
            }
        }
    }
}

/// Shared bindings make both panes use the same zoom and pan. Each pane
/// retains its aspect-fit framing; double-click resets the shared viewport.
struct StudioImage: View {
    let model: LibraryModel
    let asset: Asset
    @Binding var zoom: CGFloat
    @Binding var pan: CGSize
    @State private var image: NSImage?
    @State private var dragStart: CGSize?
    @State private var pinchStart: CGFloat?
    var body: some View {
        GeometryReader { geo in
            Group {
                if let image { Image(nsImage: image).resizable().scaledToFit() }
                else { ContentUnavailableView("Image unavailable", systemImage: "photo") }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(zoom).offset(pan)
            .frame(width: geo.size.width, height: geo.size.height).clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture().onChanged { value in
                if dragStart == nil { dragStart = pan }
                pan = CGSize(width: (dragStart?.width ?? 0) + value.translation.width, height: (dragStart?.height ?? 0) + value.translation.height)
            }.onEnded { _ in dragStart = nil })
            .simultaneousGesture(MagnificationGesture().onChanged { value in
                if pinchStart == nil { pinchStart = zoom }
                zoom = min(12, max(1, (pinchStart ?? 1) * value))
            }.onEnded { _ in pinchStart = nil })
            .modifier(ImmediateClick(doubleClick: { zoom = 1; pan = .zero }))
        }
        .background(.black.opacity(0.9))
        .task(id: asset.id) {
            image = NSImage(contentsOf: model.repository.fileURL(for: asset))
                ?? NSImage(contentsOf: model.repository.thumbnailURL(for: asset))
        }
    }
}

struct CompareWorkspace: View {
    let model: LibraryModel
    @State private var left: UUID?
    @State private var right: UUID?
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    private var images: [Asset] { model.visibleAssets.filter { $0.kind == .image } }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Linked zoom & pan · pinch or use the slider · double-click to reset").foregroundStyle(.secondary)
                Spacer()
                Slider(value: $zoom, in: 1...12).frame(width: 150)
                Button("Fit") { zoom = 1; pan = .zero }
            }.font(.caption)
            if images.count < 2 { ContentUnavailableView("Choose a collection with two images", systemImage: "rectangle.split.2x1") }
            else {
                HStack(spacing: 12) { pane(selection: $left); pane(selection: $right) }
            }
        }.padding(18)
        .onAppear {
            let chosen = images.filter { model.selectedIDs.contains($0.id) }
            left = (chosen.first ?? images.first)?.id
            right = (chosen.dropFirst().first ?? images.dropFirst().first)?.id
        }
    }
    private func pane(selection: Binding<UUID?>) -> some View {
        VStack {
            Picker("Image", selection: selection) {
                ForEach(images) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden()
            if let asset = images.first(where: { $0.id == selection.wrappedValue }) {
                StudioImage(model: model, asset: asset, zoom: $zoom, pan: $pan)
                Text([asset.width.flatMap { width in asset.height.map { "\(width) × \($0)" } }, asset.sizeLabel]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity)
        .onChange(of: selection.wrappedValue) { _, _ in zoom = 1; pan = .zero }
    }
}

struct CullingWorkspace: View {
    let model: LibraryModel
    @State private var ids: [UUID] = []
    @State private var index = 0
    @State private var autoAdvance = true
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @FocusState private var focused: Bool
    private var asset: Asset? { ids.indices.contains(index) ? model.assets.first { $0.id == ids[index] && !$0.isTrashed } : nil }
    var body: some View {
        VStack(spacing: 12) {
            if let asset {
                HStack {
                    Text(asset.name).font(.headline)
                    Spacer()
                    Text("\(index + 1) / \(ids.count) · \(asset.reviewDecision?.capitalized ?? "Unreviewed")")
                        .monospacedDigit()
                    Toggle("Auto-advance", isOn: $autoAdvance).toggleStyle(.checkbox)
                }
                StudioImage(model: model, asset: asset, zoom: $zoom, pan: $pan)
                HStack {
                    Button { step(-1) } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }.disabled(index == 0)
                    Spacer()
                    Button("Reject") { decide("reject") }.keyboardShortcut("x", modifiers: [])
                        .buttonStyle(.bordered).foregroundStyle(.red)
                    Button("Keep") { decide("keep") }.keyboardShortcut("p", modifiers: [])
                        .buttonStyle(.borderedProminent)
                    Button("Unreviewed") { decide(nil) }.keyboardShortcut("u", modifiers: [])
                    Divider().frame(height: 20)
                    HStack(spacing: 2) {
                        ForEach(1...5, id: \.self) { star in
                            Button {
                                model.mutate(asset.id) { $0.rating = star }; if autoAdvance { step(1) }
                            } label: {
                                Image(systemName: star <= asset.rating ? "star.fill" : "star")
                                    .foregroundStyle(star <= asset.rating ? Color.accentColor : Color.secondary)
                            }.keyboardShortcut(KeyEquivalent(Character("\(star)")), modifiers: [])
                                .help("Rate \(star) \(star == 1 ? "star" : "stars")")
                        }
                        Button("Clear") { model.mutate(asset.id) { $0.rating = 0 } }
                            .keyboardShortcut("0", modifiers: []).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { step(1) } label: {
                        Label("Next", systemImage: "chevron.right")
                    }.disabled(index == ids.count - 1)
                }
                Text("P keep · X reject · U clear decision · 0–5 rate · arrows navigate. Reject marks the image for review; files stay in the library.")
                    .font(.caption).foregroundStyle(.secondary)
            } else { ContentUnavailableView("No images to review", systemImage: "photo") }
        }.padding(18).focusable().focused($focused)
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onAppear { ids = model.visibleAssets.filter { $0.kind == .image }.map(\.id); focused = true }
    }
    private func step(_ delta: Int) { index = min(max(0, index + delta), max(0, ids.count - 1)); zoom = 1; pan = .zero }
    private func decide(_ decision: String?) {
        guard let asset else { return }
        model.mutate(asset.id) { $0.reviewDecision = decision }
        if autoAdvance { step(1) }
    }
}

struct SimilarityWorkspace: View {
    let model: LibraryModel
    @State private var pairs: [SimilarImagePair] = []
    @State private var scanning = false
    @State private var failure: String?
    @State private var scanTask: Task<Void, Never>?
    @State private var sensitivity = 6.0
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Exact byte duplicates are already skipped during import. This review looks for similar image compositions, including alternate encodings and crops.").foregroundStyle(.secondary)
            HStack {
                Text("Similarity tolerance")
                Slider(value: $sensitivity, in: 0...12, step: 1).frame(width: 180)
                Text("\(Int(sensitivity)) / 64").monospacedDigit()
                Button(scanning ? "Scanning…" : "Scan library") { scan() }.disabled(scanning)
                if scanning { ProgressView().controlSize(.small); Button("Cancel") { scanTask?.cancel(); scanning = false } }
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            Text("Candidates need a visual check. Plain colors and simple layouts can look similar to the scanner.").font(.caption)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(pairs) { pair in
                        if let a = model.assets.first(where: { $0.id == pair.first && !$0.isTrashed }),
                           let b = model.assets.first(where: { $0.id == pair.second && !$0.isTrashed }) {
                            HStack(alignment: .top) {
                                candidate(a); candidate(b)
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(pair.exact ? "Exact duplicate" : "Possible match · \(pair.difference) / 64 differences")
                                    Button("Compare this pair") { model.selectedIDs = [a.id, b.id]; model.studioTab = .compare }
                                    Button("Stack this pair") { model.selectedIDs = [a.id, b.id]; model.stackSelection() }
                                }.frame(width: 250)
                            }.padding(12).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: PanelMetrics.cornerCard, style: .continuous))
                        }
                    }
                    if !scanning && pairs.isEmpty { Text("No candidates. Run a scan to review the library.").foregroundStyle(.secondary).padding() }
                }
            }
        }.padding(18).onDisappear { scanTask?.cancel() }
    }
    private func candidate(_ asset: Asset) -> some View {
        VStack {
            ThumbnailView(asset: asset, repository: model.repository, revision: model.thumbnailRevision).frame(width: 230, height: 150)
            Text(asset.name).lineLimit(1)
            Text(asset.sizeLabel).font(.caption).foregroundStyle(.secondary)
            Button("Move this to Trash", role: .destructive) { model.mutate(asset.id) { $0.isTrashed = true } }
        }.frame(width: 240)
    }
    private func scan() {
        scanning = true; failure = nil
        let assets = model.assets
        scanTask = Task {
            do { let result = try await model.repository.similarImages(in: assets, tolerance: Int(sensitivity)); try Task.checkCancellation(); pairs = result }
            catch is CancellationError { }
            catch { failure = error.localizedDescription }
            scanning = false
        }
    }
}
