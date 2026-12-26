import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What needs to be known about a picture, without holding on to its pixels.
public struct Picture: Sendable {
    public let width: Int, height: Int
    /// The same only for the same pixels, stored the same way, with the same metadata.
    public let identity: Data
    /// A small PNG for the list.
    public let thumbnail: Data

    static let mostPixels = 200_000_000
    /// Above this, the file itself is compared: decoding would take too much memory.
    static let mostDecoded = 50_000_000
    /// What a row can show, in the pixels of a sharp display.
    static let shown = CGSize(width: 908, height: 528)
    private static let unkept = [kCGImageSourceShouldCache: false] as CFDictionary

    init(_ data: Data, type: String) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, Self.unkept), CGImageSourceGetCount(source) > 0,
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, Self.unkept) as? [String: Any],
              let w = about[kCGImagePropertyPixelWidth as String] as? Int, let h = about[kCGImagePropertyPixelHeight as String] as? Int,
              w > 0, h > 0 else { throw Clipping.Problem.unreadable }
        guard w <= Self.mostPixels / h else { throw Clipping.Problem.tooLarge }
        let turned = (about[kCGImagePropertyOrientation as String] as? Int ?? 1) > 4
        (width, height) = turned ? (h, w) : (w, h)

        var hash = SHA256()
        let decoded: Bool = autoreleasepool {
            guard CGImageSourceGetCount(source) == 1, w * h <= Self.mostDecoded,
                  let image = CGImageSourceCreateImageAtIndex(source, 0, Self.unkept), let pixels = image.dataProvider?.data as Data? else { return false }
            let used = (image.width * image.bitsPerPixel + 7) / 8
            guard image.height > 0, pixels.count >= image.bytesPerRow * (image.height - 1) + used else { return false }
            hash.update(data: Data("\(image.width) \(image.height) \(image.bitsPerComponent) \(image.bitsPerPixel) \(image.bitmapInfo.rawValue)".utf8))
            hash.update(data: image.colorSpace?.copyICCData() as Data? ?? Data("\(String(describing: image.colorSpace?.name))".utf8))
            hash.update(data: Data(Self.listed(about).utf8))
            pixels.withUnsafeBytes { bytes in
                // Row by row: what pads a row out means nothing.
                for y in 0..<image.height { hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[(y * image.bytesPerRow)..<(y * image.bytesPerRow + used)])) }
            }
            return true
        }
        if !decoded { hash.update(data: data) }
        identity = Data(hash.finalize())

        let scale = min(1, Self.shown.width / CGFloat(width), Self.shown.height / CGFloat(height))
        guard let small = Self.scaled(source, to: Int((CGFloat(max(width, height)) * scale).rounded(.up))),
              let png = Self.png(small) else { throw Clipping.Problem.unreadable }
        thumbnail = png
    }

    /// Metadata in one fixed order: resolution, orientation, profile, dates and the rest.
    private static func listed(_ value: Any) -> String {
        if let d = value as? [String: Any] { return "{" + d.keys.sorted().map { "\($0)=\(listed(d[$0]!))" }.joined(separator: ";") + "}" }
        if let a = value as? [Any] { return "[" + a.map(listed).joined(separator: ",") + "]" }
        return "\(value)"
    }

    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, nil)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }

    /// The same pixels and metadata as PNG.
    static func converted(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, unkept) else { return nil }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageFromSource(to, source, 0, nil)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }

    private static func scaled(_ source: CGImageSource, to side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, side), kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false,
        ] as CFDictionary)
    }

    /// Decodes at most `side` pixels along the longer edge.
    public static func decode(_ data: Data, side: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, unkept).flatMap { scaled($0, to: side) }
    }
}
