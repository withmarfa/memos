import Foundation

struct ExportPicture: Sendable {
    let name: String
    let data: Data
}

// The memo's Markdown beside the `images` folder its references name.
struct MemoFolder: Sendable {
    let markdown: String
    let pictures: [ExportPicture]

    func write(to folder: URL) throws {
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) {
            guard isFolder.boolValue else { throw ExportError.fileInTheWay(folder.lastPathComponent) }
            try add(to: folder, named: Self.markdownName(in: folder))
        } else {
            try create(folder)
        }
    }

    static func markdownName(in folder: URL) -> String {
        let name = folder.lastPathComponent
        return name.lowercased().hasSuffix(".md") ? name : name + ".md"
    }

    private func create(_ folder: URL) throws {
        let files = FileManager.default
        let staging = files.temporaryDirectory.appending(path: "Export-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        try add(to: staging, named: Self.markdownName(in: folder))
        if renamex_np(staging.path, folder.path, UInt32(RENAME_EXCL)) == 0 { return }
        // Nothing can be renamed onto another disk, so the folder is made and filled there.
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do { try add(to: folder, named: Self.markdownName(in: folder)) } catch {
            rmdir(folder.path)
            throw error
        }
    }

    private func add(to folder: URL, named name: String) throws {
        let files = FileManager.default
        let images = folder.appending(path: ImageReference.folder)
        var madeImages = false
        var added: [URL] = []
        do {
            if !pictures.isEmpty {
                var isFolder: ObjCBool = false
                if !files.fileExists(atPath: images.path, isDirectory: &isFolder) {
                    try files.createDirectory(at: images, withIntermediateDirectories: false)
                    madeImages = true
                } else if !isFolder.boolValue {
                    throw ExportError.fileInTheWay("\(folder.lastPathComponent)/\(ImageReference.folder)")
                }
                for picture in pictures {
                    let destination = images.appending(path: picture.name)
                    // A picture's name is made from its bytes, so one already there is the same picture.
                    guard !files.fileExists(atPath: destination.path) else { continue }
                    try picture.data.write(to: destination, options: .atomic)
                    added.append(destination)
                }
            }
            try Data(markdown.utf8).write(to: folder.appending(path: name), options: .atomic)
        } catch {
            for url in added { try? files.removeItem(at: url) }
            // Removes the folder only while it is empty.
            if madeImages { rmdir(images.path) }
            throw error
        }
    }
}
