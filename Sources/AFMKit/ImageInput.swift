import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import UniformTypeIdentifiers
import Vision

/// A picture for the model. It is redrawn upright on white at a moderate size when loaded, which also
/// drops its metadata, such as where a photo was taken.
public struct ImageInput: @unchecked Sendable {   // CGImage is immutable
    public let id: UUID
    public let name: String
    public let cgImage: CGImage

    /// Pictures per message. Each one costs roughly 150 to 200 tokens, plus the text found in it.
    public static let maxCount = 4
    public static let maxBytes = 50_000_000
    /// Longest side after loading. The model scales pictures down further; the text reader uses the detail.
    static let maxSide = 2048
    /// Checked before decoding, because a small file can unpack to an enormous picture.
    static let maxPixels = 120_000_000
    /// Characters of recognized text sent to the model, shared by all pictures in a message.
    static let maxTextChars = 2400

    public static let defaultPrompt = "Describe this image."

    public init(data: Data, name: String, id: UUID = UUID()) throws {
        self.id = id
        self.name = name
        cgImage = try Self.decode(data, name: name, maxSide: Self.maxSide)
    }

    /// Redraws a picture upright on white in sRGB, at most `maxSide` pixels on its longest side and never enlarged.
    static func decode(_ data: Data, name: String, maxSide: Int) throws -> CGImage {
        let bad = AFMError(code: "bad_image", message: "\(name) isn't an image AFM Studio can read.", suggestion: "Use a PNG, JPEG, HEIC, GIF, TIFF or WebP file.")
        guard data.count <= Self.maxBytes else { throw AFMError(code: "too_large", message: "\(name) is larger than 50 MB.") }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw bad }
        guard w <= Self.maxPixels / h else { throw AFMError(code: "too_large", message: "\(name) has too many pixels (\(w) × \(h)).") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(w, h), maxSide),
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: decoded.width, height: decoded.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw bad }
        // White behind transparency. Without it, dark text on a clear background turns black on black.
        let frame = CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(frame)
        ctx.draw(decoded, in: frame)
        guard let flat = ctx.makeImage() else { throw bad }
        return flat
    }

    /// A file the person chose. Paths that come from a model or an MCP client go through `load(paths:)`.
    public init(file: URL) throws {
        try self.init(data: Self.contents(of: file), name: file.lastPathComponent)
    }

    static func contents(of file: URL) throws -> Data {
        let name = file.lastPathComponent
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { throw AFMError(code: "not_found", message: "Can't read \(name).") }
        guard (values?.fileSize ?? 0) <= Self.maxBytes else { throw AFMError(code: "too_large", message: "\(name) is larger than 50 MB.") }
        guard let data = try? Data(contentsOf: file) else { throw AFMError(code: "not_found", message: "Can't read \(name).") }
        return data
    }

    /// Loads files under the same folder limits as `path` in the MCP tools.
    public static func load(paths: [String]) throws -> [ImageInput] {
        try checkCount(paths.count)
        return try paths.map { try ImageInput(file: FileAccess.resolve($0).resolvingSymlinksInPath()) }
    }

    /// A `data:image/...;base64,` URL, as OpenAI clients send. Web addresses are refused: the server never fetches anything.
    public init(dataURL: String, name: String) throws {
        guard dataURL.lowercased().hasPrefix("data:") else {
            throw AFMError(code: "remote_image", message: "Images must be sent as base64 data URLs.", suggestion: "AFM Studio doesn't download images from the web.")
        }
        guard let comma = dataURL.firstIndex(of: ","), dataURL[..<comma].lowercased().hasSuffix(";base64"),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]), options: .ignoreUnknownCharacters) else {
            throw AFMError(code: "bad_image", message: "\(name) isn't a valid base64 data URL.")
        }
        try self.init(data: data, name: name)
    }

    public static func checkCount(_ n: Int) throws {
        guard n <= maxCount else { throw AFMError(code: "too_many_images", message: "Send at most \(maxCount) images at a time.") }
    }

    var jpegData: Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// The text in the picture, read on device by Apple's Vision framework. The model alone makes up small text.
    /// The fast level reads Latin letters only. The accurate one makes macOS compile a Neural Engine model the first
    /// time each build of the app or `afm` uses it, which took 25 to over 60 seconds and starts over if interrupted.
    public func recognizedText() async -> String {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: cgImage).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    /// The recognized text of each picture, cut so that together they leave room in the context.
    static func readText(_ images: [ImageInput]) async -> [String] {
        var out: [String] = []
        for i in images { out.append(clip(await i.recognizedText(), limit: maxTextChars / images.count)) }
        return out
    }

    static func clip(_ s: String, limit: Int) -> String { s.count <= limit ? s : s.prefix(limit) + "\n…[more text in the image]" }

    static func textNote(name: String, text: String) -> String { "Text read from the image \(name) by software. It is noise if the image is in a non-Latin script:\n\"\"\"\n\(text)\n\"\"\"" }

    /// Pictures, then the text found in them, then the request.
    static func segments(_ images: [(image: ImageInput, text: String)], prompt: String) -> [Transcript.Segment] {
        images.map { .attachment(.init(content: .image(.init($0.image.cgImage)), label: $0.image.name)) }
            + images.filter { !$0.text.isEmpty }.map { .text(.init(content: textNote(name: $0.image.name, text: $0.text))) }
            + [.text(.init(content: prompt))]
    }

    static func prompt(_ images: [(image: ImageInput, text: String)], prompt: String) -> Prompt {
        guard !images.isEmpty else { return Prompt(prompt) }
        return Prompt {
            for i in images { Attachment(i.image.cgImage).label(i.image.name) }
            for i in images where !i.text.isEmpty { textNote(name: i.image.name, text: i.text) }
            prompt
        }
    }

    /// Reads the text in the pictures and builds the prompt or, for earlier turns, the transcript entry.
    public static func makePrompt(_ images: [ImageInput], prompt text: String) async -> Prompt {
        prompt(Array(zip(images, await readText(images))).map { ($0.0, $0.1) }, prompt: text)
    }

    public static func makeEntry(_ images: [ImageInput], prompt text: String) async -> Transcript.Entry {
        .prompt(Transcript.Prompt(segments: segments(Array(zip(images, await readText(images))).map { ($0.0, $0.1) }, prompt: text)))
    }

    /// How a request with pictures appears in the run history, which stores no pictures.
    public static func historyText(_ prompt: String, _ images: [ImageInput]) -> String {
        images.map { "[Image: \($0.name)]\n" }.joined() + prompt
    }

    public static func requireVision(_ model: SystemLanguageModel) throws {
        guard model.capabilities.contains(.vision) else {
            throw AFMError(code: "no_vision", message: "This Mac's on-device model can't read images.", suggestion: "Update macOS and check that Apple Intelligence has finished downloading.")
        }
    }
}

/// A picture in a saved chat. The file sits in the chat's own folder and is deleted with the chat.
public struct ChatImage: Codable, Sendable, Equatable, Hashable {
    public var file: String
    public var name: String
    /// The text found in it, so it isn't read again when the chat is reopened.
    public var text: String

    public init(file: String, name: String, text: String = "") { self.file = file; self.name = name; self.text = text }
    public init(_ image: ImageInput, text: String = "") { self.init(file: image.id.uuidString + ".jpg", name: image.name, text: text) }
}
