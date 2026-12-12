import Foundation
import Vision
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

public enum AnalysisError: LocalizedError {
    case unsupportedImage
    case illustratorPreviewUnavailable
    case recognitionFailed(String)
    case localModelUnavailable(String)
    case invalidResponse(String)
    public var errorDescription: String? {
        switch self {
        case .unsupportedImage: "This format cannot be decoded for visual analysis on this Mac."
        case .illustratorPreviewUnavailable: "This Illustrator file has no readable PDF preview. Save it in Illustrator with ‘Create PDF Compatible File’ enabled, then import it again."
        case .recognitionFailed(let message): "On-device recognition failed: \(message)"
        case .localModelUnavailable(let message): message
        case .invalidResponse(let detail):
            detail.isEmpty ? "The model returned an incomplete description. Try organizing this asset again."
                : "The model returned an incomplete description (\(detail)). Try organizing this asset again."
        }
    }
}

/// Inference runs serially away from the UI and the repository connection.
public actor AssetAnalyzer {
    private var validatedModel: String?
    public init() {}

    public func analyze(asset: Asset, fileURL: URL, settings: AutomationSettings, thumbnailURL: URL? = nil) async throws -> AssetAnalysis {
        try Task.checkCancellation()
        let categories = settings.validCategories
        guard asset.isVisualImage || asset.kind == .video else {
            return AssetAnalysis(engine: "File properties", description: "\(asset.kind.label) reference in \(asset.fileExtension) format (\(asset.sizeLabel)).",
                category: CategoryClassifier.category(labels: [], kind: asset.kind, categories: categories),
                tags: [asset.kind.rawValue, asset.fileExtension.lowercased()])
        }

        let image: CGImage
        if asset.kind == .video {
            let poster = thumbnailURL ?? ThumbnailCache.url(in: fileURL.deletingLastPathComponent().deletingLastPathComponent(), id: asset.id)
            if let source = CGImageSourceCreateWithURL(poster as CFURL, nil),
               let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                image = decoded
            } else {
                let video = AVURLAsset(url: fileURL)
                let duration = (try? await video.load(.duration).seconds) ?? 0
                let capture = duration.isFinite && duration > 0 ? min(10, duration / 3) : 0
                let generator = AVAssetImageGenerator(asset: video)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1536, height: 1536)
                image = try await generator.image(at: CMTime(seconds: capture, preferredTimescale: 600)).image
            }
        } else {
            image = try Self.imageForAnalysis(at: fileURL)
        }
        try Task.checkCancellation()

        if settings.engine != .appleVision {
            let imageData = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(imageData, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw AnalysisError.unsupportedImage
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw AnalysisError.unsupportedImage }
            if settings.engine == .ollama {
                let client = LocalVisionClient()
                if validatedModel != settings.model {
                    try await client.validate(model: settings.model)
                    validatedModel = settings.model
                }
                return try await client.analyze(image: imageData as Data, settings: settings)
            }
            let credential: String
            if settings.engine == .chatGPT {
                guard settings.allowChatGPTImageUploads == true else { throw ProviderError.uploadNotApproved }
                guard let accountID = settings.chatGPTAccountID else { throw ProviderError.signIn("Continue with ChatGPT in Organization Settings first.") }
                credential = try await ChatGPTAccounts.shared.accessToken(accountID: accountID)
            } else {
                let connection = settings.connection(for: settings.engine)
                guard connection.uploadsApproved(for: settings.engine) else { throw ProviderError.uploadNotApproved }
                credential = try ProviderSecrets().apiKey(for: connection, engine: settings.engine)
            }
            return try await RemoteVisionClient().analyze(image: imageData as Data, settings: settings, credential: credential)
        }

        let classify = VNClassifyImageRequest()
        let recognizeText = VNRecognizeTextRequest()
        recognizeText.recognitionLevel = .accurate
        recognizeText.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        var warnings: [String] = []
        var classificationSucceeded = false
        var textSucceeded = false
        do { try handler.perform([classify]); classificationSucceeded = true }
        catch { warnings.append("Image classification was unavailable.") }
        try Task.checkCancellation()
        do { try handler.perform([recognizeText]); textSucceeded = true }
        catch { warnings.append("Text recognition was unavailable.") }
        guard classificationSucceeded || textSucceeded else {
            throw AnalysisError.recognitionFailed("Neither image nor text recognition is available.")
        }
        let labels = (classify.results ?? []).filter { $0.confidence >= 0.18 }.prefix(8).map {
            DetectedLabel(name: $0.identifier.replacingOccurrences(of: "_", with: " ").lowercased(), confidence: $0.confidence)
        }
        let text = (recognizeText.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.4 }
            .map(\.string).joined(separator: "\n")
        let category = CategoryClassifier.category(labels: labels, kind: asset.kind, categories: categories)
        let orientation = image.width == image.height ? "Square" : image.width > image.height ? "Landscape-format" : "Portrait-format"
        var description = "\(orientation) \(asset.kind == .video ? "video frame" : "image")."
        if !labels.isEmpty { description += " Likely subjects: " + labels.prefix(4).map(\.name).joined(separator: ", ") + "." }
        if !text.isEmpty { description += " Visible text: “" + String(text.replacingOccurrences(of: "\n", with: " ").prefix(300)) + "”." }
        if labels.isEmpty && text.isEmpty { description += " No subjects or readable text were identified with sufficient confidence." }
        var tags = labels.map(\.name)
        if !text.isEmpty { tags.append("contains text") }
        if asset.kind == .video { tags.append("video") }
        return AssetAnalysis(engine: "Apple Vision", description: description, category: category,
            tags: tags, recognizedText: text, warning: warnings.isEmpty ? nil : warnings.joined(separator: " "))
    }

    static func imageForAnalysis(at url: URL) throws -> CGImage {
        guard let decoded = RasterImage.load(url, maxPixelSize: 1536) else {
            if url.pathExtension.lowercased() == "ai" { throw AnalysisError.illustratorPreviewUnavailable }
            throw AnalysisError.unsupportedImage
        }
        guard VectorImage.supports(url) else { return decoded.image }
        // JPEG has no alpha. Composite vector artwork onto white so black
        // strokes on a transparent SVG do not disappear into a black background.
        let image = decoded.image
        guard let context = CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw AnalysisError.unsupportedImage }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        guard let flattened = context.makeImage() else { throw AnalysisError.unsupportedImage }
        return flattened
    }
}
