import Foundation
import UniformTypeIdentifiers

/// Files for a drag. Web pages, and the apps built like them, take a dropped
/// picture only as a file. So a picture that is dragged gets one, when the
/// other app asks for it: in CLIP's own private folder, for a short time.
extension Store {
    private var handouts: URL { directory.appendingPathComponent("dragged") }

    /// The formats of an item, without reading them. One list for each part.
    public func types(_ id: Int64) throws -> [[String]] { try outline(id) }

    /// A copy of the picture as a file, at its full resolution. Its folder starts
    /// with the number of the item, so that it goes when the item goes.
    public func handOut(_ id: Int64, name: String) throws -> URL {
        guard let (stored, type, packed) = try source(id) else { throw Failure(message: "The image is no longer there.") }
        let manager = FileManager.default
        let folder = handouts.appendingPathComponent("\(id)-\(UUID().uuidString.lowercased())")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            // Few apps take TIFF. PNG keeps every pixel of it.
            let png = type == Format.tiff ? try autoreleasepool { try picture(id).flatMap(Picture.converted) } : nil
            let file = folder.appendingPathComponent(name).appendingPathExtension(png != nil ? "png" : UTType(type)?.preferredFilenameExtension ?? "png")
            if let png { try Self.write(png, to: file) }
            else if packed { try Self.write(try picture(id) ?? Data(), to: file) }
            // On the same disk this shares the blocks of the original, whatever its size.
            else { try manager.copyItem(at: stored, to: file) }
            return file
        } catch {
            try? manager.removeItem(at: folder)
            throw error
        }
    }

    /// Words as a UTF-8 text file, for apps that take only files. It goes when any of the items goes.
    public func handOut(_ text: String, of ids: [Int64], name: String) throws -> URL {
        let folder = handouts.appendingPathComponent("\(ids.map(String.init).joined(separator: "+"))-\(UUID().uuidString.lowercased())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent(name).appendingPathExtension("txt")
        do { try Self.write(Data(text.utf8), to: file) } catch { try? FileManager.default.removeItem(at: folder); throw error }
        return file
    }
    /// For a document of several items. TIFF becomes PNG here too.
    public func part(_ id: Int64, isPicture: Bool) throws -> Combined.Part {
        guard isPicture else { return Combined.Part(content: try content(id)) }
        guard let (_, type, _) = try source(id), let data = try picture(id) else { throw Failure(message: "The image is no longer there.") }
        if type == Format.tiff, let png = autoreleasepool(invoking: { Picture.converted(data) }) { return Combined.Part(content: [], picture: ("public.png", png)) }
        return Combined.Part(content: [], picture: (type, data))
    }

    public func takeBack(_ files: [URL]) { for f in files where f.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "dragged" { try? FileManager.default.removeItem(at: f.deletingLastPathComponent()) } }
    public func takeBackAll() { try? FileManager.default.removeItem(at: handouts) }
    func takeBack(items ids: Set<Int64>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: handouts.path)) ?? [] {
            if let of = name.split(separator: "-").first?.split(separator: "+").compactMap({ Int64($0) }), !ids.isDisjoint(with: of) { try? FileManager.default.removeItem(at: handouts.appendingPathComponent(name)) }
        }
    }
}
