import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// What to do to one photo of an item for sale.
public struct PhotoEdit: Sendable, Equatable {
    /// Put the item on white and crop around it. Needs a mask.
    public var removeBackground = true
    public var improveLight = true
    /// From -1 (cooler) to 1 (warmer). Left to the person: software can't tell yellow light from a yellow item.
    public var warmth = 0.0
    /// The photo is here to show damage or wear: its background, light and color stay as they are.
    public var showsFlaw = false
    /// Areas to paint over, as fractions of the photo's size from the bottom left. They apply to every photo, flaws too.
    public var covers: [CGRect] = []

    public init() {}
}

/// Which pixels belong to the item: 255 is the item and 0 the background, in rows from the top.
public struct PhotoMask: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, pixels.count == width * height else { return nil }
        self.width = width; self.height = height; self.pixels = pixels
    }

    init?(_ buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        let isFloat = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float
        guard isFloat || CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 else { return nil }
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let row = base + y * stride
            if isFloat {
                let p = row.assumingMemoryBound(to: Float.self)
                for x in 0..<w { out[y * w + x] = UInt8(max(0, min(1, p[x])) * 255) }
            } else {
                let p = row.assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { out[y * w + x] = p[x] }
            }
        }
        self.init(width: w, height: h, pixels: out)
    }

    /// The item's bounds as fractions of the photo's size from the bottom left, or nil when the mask is empty.
    public var bounds: CGRect? {
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] > 127 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        return CGRect(x: CGFloat(minX) / w, y: 1 - CGFloat(maxY + 1) / h, width: CGFloat(maxX - minX + 1) / w, height: CGFloat(maxY - minY + 1) / h)
    }

    /// Whether the item runs off the photo. A cutout can't bring back what isn't in the picture.
    public var isCutOff: Bool {
        func runs(_ count: Int, along length: Int) -> Bool { count * 50 > length }   // more than 2% of a side
        let top = (0..<width).count { pixels[$0] > 127 }
        let bottom = (0..<width).count { pixels[(height - 1) * width + $0] > 127 }
        let left = (0..<height).count { pixels[$0 * width] > 127 }
        let right = (0..<height).count { pixels[$0 * width + width - 1] > 127 }
        return runs(top, along: width) || runs(bottom, along: width) || runs(left, along: height) || runs(right, along: height)
    }

    var cgImage: CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let gray = CGColorSpace(name: CGColorSpace.linearGray) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: gray,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// Cleans up photos for a listing with Vision and Core Image. Nothing is generated: every pixel of the item
/// comes from the photo. The file itself is never changed.
public enum ListingPhotos {
    /// eBay takes up to 24 photos per listing and recommends about 1600 × 1600 pixels.
    public static let maxCount = 24
    public static let targetSide = 1600
    /// eBay refuses photos with a longest side under this.
    public static let minSide = 500
    /// Longest side a photo is worked on at, which leaves detail to crop into.
    static let workSide = 3000

    /// The photo upright in sRGB, without its metadata. It is never enlarged.
    public static func decode(_ data: Data, name: String, maxSide: Int? = nil) throws -> CGImage {
        try ImageInput.decode(data, name: name, maxSide: maxSide ?? workSide)
    }

    public static func read(_ file: URL) throws -> Data {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        return try ImageInput.contents(of: file)
    }

    /// The item in the photo, or nil when nothing stands out from the background.
    public static func mask(of image: CGImage) throws -> PhotoMask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { return nil }
        guard let mask = PhotoMask(try result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler)), mask.bounds != nil else { return nil }
        return mask
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Applies `edit`. The result is at most `maxSide` pixels on its longest side and never enlarged.
    public static func render(_ image: CGImage, mask: PhotoMask?, edit: PhotoEdit, maxSide: Int = targetSide) throws -> CGImage {
        let failed = AFMError(code: "photo_failed", message: "The photo couldn't be processed.")
        guard let covered = edit.covers.isEmpty ? image : cover(image, edit.covers) else { throw failed }
        var photo = CIImage(cgImage: covered)
        let frame = photo.extent
        var crop = frame
        if !edit.showsFlaw {
            if edit.improveLight { photo = improved(photo) }
            if edit.warmth != 0 { photo = warmed(photo, edit.warmth) }
            if edit.removeBackground, let mask, let box = mask.bounds {
                guard let gray = mask.cgImage else { throw failed }
                let scaled = CIImage(cgImage: gray).transformed(by: CGAffineTransform(scaleX: frame.width / CGFloat(mask.width), y: frame.height / CGFloat(mask.height)))
                photo = photo.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .white).cropped(to: frame), kCIInputMaskImageKey: scaled])
                // A square with a little room around the item.
                let item = CGRect(x: box.minX * frame.width, y: box.minY * frame.height, width: box.width * frame.width, height: box.height * frame.height)
                let side = (max(item.width, item.height) * 1.12).rounded(.up)
                crop = CGRect(x: (item.midX - side / 2).rounded(), y: (item.midY - side / 2).rounded(), width: side, height: side)
                photo = photo.composited(over: CIImage(color: .white))
            } else {
                photo = photo.clampedToExtent()
            }
        } else {
            photo = photo.clampedToExtent()
        }
        let scale = min(1, CGFloat(maxSide) / max(crop.width, crop.height))
        photo = photo.cropped(to: crop.insetBy(dx: -8, dy: -8)).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        if scale < 1 { photo = photo.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1]) }
        let out = CGRect(x: 0, y: 0, width: max(1, (crop.width * scale).rounded()), height: max(1, (crop.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let result = context.createCGImage(photo.composited(over: CIImage(color: .white)), from: out, format: .RGBA8, colorSpace: space) else { throw failed }
        return result
    }

    /// Apple's automatic tone fix at part strength. The filters that shift colors are left out, so the item keeps its own.
    private static func improved(_ photo: CIImage) -> CIImage {
        var fixed = photo
        for filter in photo.autoAdjustmentFilters(options: [.redEye: false]) where ["CIToneCurve", "CIHighlightShadowAdjust"].contains(filter.name) {
            filter.setValue(fixed, forKey: kCIInputImageKey)
            fixed = filter.outputImage ?? fixed
        }
        return photo.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: fixed, kCIInputTimeKey: 0.6]).cropped(to: photo.extent)
    }

    private static func warmed(_ photo: CIImage, _ warmth: Double) -> CIImage {
        let w = max(-1, min(1, warmth)) * 0.35
        return photo.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + w, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1 - w, w: 0),
        ])
    }

    /// Paints each area in one solid color. Blurring or pixelating can be undone; this can't.
    private static func cover(_ image: CGImage, _ boxes: [CGRect]) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.45, green: 0.45, blue: 0.45, alpha: 1)
        for b in boxes {
            let r = CGRect(x: b.minX * w, y: b.minY * h, width: b.width * w, height: b.height * h)
            let pad = max(3, min(r.width, r.height) * 0.15)
            ctx.fill(r.insetBy(dx: -pad, dy: -pad).integral)
        }
        return ctx.makeImage()
    }

    /// A JPEG with no metadata: no place, time or camera.
    public static func jpeg(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Makes a new folder in `parent`. It never reuses one, so nothing already saved is replaced.
    public static func newFolder(named name: String, in parent: URL) throws -> URL {
        let cleaned = String(name.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        let base = cleaned.isEmpty ? "Listing photos" : cleaned
        var url = parent.appendingPathComponent(base, isDirectory: true), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = parent.appendingPathComponent("\(base) \(n)", isDirectory: true)
            n += 1
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// 01.jpg, 02.jpg and so on, in the order the listing shows them.
    public static func fileName(_ index: Int) -> String { String(format: "%02d.jpg", index + 1) }
}
