import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ImageExport {
    enum Failure: Error { case unavailable }

    let data: Data
    let type: ImageType

    static func load(_ reference: String, from images: any ImageStore) async throws -> ImageExport {
        guard ImageReference.isOurs(reference), let url = await images.url(for: reference) else { throw Failure.unavailable }
        let data = try Data(contentsOf: url)
        guard let type = ImageType(sniffing: data) else { throw Failure.unavailable }
        return ImageExport(data: data, type: type)
    }

    var suggestedName: String { "Image.\(type.fileExtension)" }

    var contentType: UTType { UTType(filenameExtension: type.fileExtension) ?? .image }

    func write(to destination: URL) throws {
        try data.write(to: destination, options: .atomic)
    }
}

// A photograph holds many times the pixels a page shows, which made a memo of ten a file of over 100 MB.
enum PrintSize {
    // About 300 to the inch across the text of a page.
    static let longestSide = 2400

    @concurrent static func fitting(_ data: Data) async -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > longestSide,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: longestSide,
              ] as CFDictionary) else { return data }
        let bitmap = NSBitmapImageRep(cgImage: image)
        let opaque = properties[kCGImagePropertyHasAlpha] as? Bool != true
        return (opaque ? bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            : bitmap.representation(using: .png, properties: [:])) ?? data
    }
}

// The web view's own image items, Download Image among them, do nothing here.
enum ImageMenu {
    static let saveTitle = "Save Image…"

    static func make(for reference: String, target: AnyObject, action: Selector) -> NSMenu? {
        guard ImageReference.isOurs(reference) else { return nil }
        let menu = NSMenu()
        let item = NSMenuItem(title: saveTitle, action: action, keyEquivalent: "")
        item.target = target
        item.representedObject = reference
        menu.addItem(item)
        return menu
    }
}
