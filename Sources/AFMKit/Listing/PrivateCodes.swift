import CoreGraphics
import Foundation
import Vision

/// A serial number, product key or barcode in a photo, which a seller usually doesn't want to publish.
public struct PrivateCode: Sendable, Equatable {
    public enum Kind: String, Sendable { case serial, productKey, barcode }
    public let kind: Kind
    /// Where it is, as fractions of the photo's size, measured from the bottom left.
    public let box: CGRect

    public init(kind: Kind, box: CGRect) { self.kind = kind; self.box = box }
}

/// Finds private codes with Apple's Vision framework. It can miss some, so the person always gets to look too.
public enum PrivateCodes {
    public struct Line: Sendable {
        public let text: String
        public let box: CGRect
        public init(_ text: String, _ box: CGRect) { self.text = text; self.box = box }
    }

    /// The fast text reader only reads upright text, and labels are often photographed sideways,
    /// so the photo is read in all four directions.
    public static func find(in image: CGImage) throws -> [PrivateCode] {
        var found: [PrivateCode] = []
        for turn in [CGImagePropertyOrientation.up, .right, .down, .left] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image, orientation: turn).perform([request])
            let lines = (request.results ?? []).compactMap { r in r.topCandidates(1).first.map { Line($0.string, r.boundingBox) } }
            found += match(lines).map { PrivateCode(kind: $0.kind, box: unturn($0.box, turn)) }
        }
        let barcodes = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image).perform([barcodes])
        // The barcode of a retail package is the same on every copy, and buyers search for it.
        let retail: Set<VNBarcodeSymbology> = [.ean13, .ean8, .upce]
        found += (barcodes.results ?? []).filter { !retail.contains($0.symbology) }.map { PrivateCode(kind: .barcode, box: $0.boundingBox) }
        return merged(found)
    }

    /// The lines that hold a private code. A label on its own ("Serial No.") points to the line beside or under it.
    public static func match(_ lines: [Line]) -> [PrivateCode] {
        var out: [PrivateCode] = []
        for (i, line) in lines.enumerated() {
            let text = line.text.uppercased()
            if text.contains(#/(?:[A-Z0-9]{5}[^A-Z0-9]{1,3}){2,4}[A-Z0-9]{5}/#), text.contains(where: \.isNumber) {
                out.append(PrivateCode(kind: .productKey, box: line.box))
                continue
            }
            let kind: PrivateCode.Kind
            let label: Range<String.Index>
            if let m = text.firstMatch(of: #/PRODUCT\s*KEY/#) {
                kind = .productKey; label = m.range
            } else if let m = text.firstMatch(of: #/SER[I1L]A[L1I]|\bS/N\b|\bSN\s*[:#]|SERVICE\s*TAG|\bIMEI|\bMEID|\bMAC\s*(?:ADDR|ID|:)/#) {
                kind = .serial; label = m.range
            } else { continue }
            out.append(PrivateCode(kind: kind, box: line.box))
            let value = text[label.upperBound...]
            if value.contains(where: \.isNumber) { continue }
            let others = lines.enumerated().filter { $0.offset != i && $0.element.text.contains(where: \.isNumber) }.map(\.element)
            let h = line.box.height
            let beside = others.filter { abs($0.box.midY - line.box.midY) < h * 0.7 && $0.box.minX >= line.box.midX }.min { $0.box.minX < $1.box.minX }
            let under = others.filter { $0.box.midY < line.box.midY && line.box.minY - $0.box.maxY < h * 1.5 && $0.box.minX < line.box.maxX && $0.box.maxX > line.box.minX }
                .max { $0.box.maxY < $1.box.maxY }
            if let b = beside ?? under { out.append(PrivateCode(kind: kind, box: b.box)) }
        }
        return out
    }

    /// Where a box found in a photo read at `turn` is in the photo itself.
    static func unturn(_ b: CGRect, _ turn: CGImagePropertyOrientation) -> CGRect {
        switch turn {
        case .down: CGRect(x: 1 - b.maxX, y: 1 - b.maxY, width: b.width, height: b.height)
        case .right: CGRect(x: 1 - b.maxY, y: b.minX, width: b.height, height: b.width)
        case .left: CGRect(x: b.minY, y: 1 - b.maxX, width: b.height, height: b.width)
        default: b
        }
    }

    /// Drops a box that another one already covers almost completely.
    static func merged(_ codes: [PrivateCode]) -> [PrivateCode] {
        var out: [PrivateCode] = []
        for c in codes.sorted(by: { $0.box.width * $0.box.height > $1.box.width * $1.box.height }) {
            let area = c.box.width * c.box.height
            let covered = out.contains { o in
                let i = o.box.intersection(c.box)
                return !i.isNull && i.width * i.height >= area * 0.9
            }
            if !covered { out.append(c) }
        }
        return out
    }
}
