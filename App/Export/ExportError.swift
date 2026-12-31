import Foundation

enum ExportError: Error {
    case fileInTheWay(String)
    case anotherMemoOpened
    case pdfNotMade
}

struct ExportFailure: LocalizedError {
    let title: String
    let cause: any Error
    var destination: URL?

    var errorDescription: String? { "“\(Memo.abbreviated(title, to: 40))” wasn’t exported" }

    var recoverySuggestion: String? {
        switch cause {
        case ExportError.fileInTheWay(let name):
            return "A file named “\(name)” is where the folder needs to go. Choose another name or place."
        case ExportError.anotherMemoOpened:
            return "Another memo opened before you saved. Open this memo again, then export it."
        case ExportError.pdfNotMade:
            return "The PDF couldn’t be made. Try again, or choose another format."
        default:
            if let diskReason { return diskReason }
            // A file error's own words can name a picture's stored file.
            if cause is MemoEditorError { return cause.localizedDescription }
            return destination == nil ? "The file couldn’t be made. Try again."
                : "The file couldn’t be saved in \(place). Try again, or choose another place."
        }
    }

    private var place: String {
        guard let destination else { return "that place" }
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: destination.path, isDirectory: &isFolder)
        return "“\((exists && isFolder.boolValue ? destination : destination.deletingLastPathComponent()).lastPathComponent)”"
    }

    private var diskReason: String? {
        var error: NSError? = cause as NSError
        while let current = error {
            switch (current.domain, current.code) {
            case (NSCocoaErrorDomain, CocoaError.fileWriteOutOfSpace.rawValue), (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)):
                return "There isn’t enough space on the disk. Free up some space, or choose another disk."
            case (NSCocoaErrorDomain, CocoaError.fileWriteNoPermission.rawValue), (NSCocoaErrorDomain, CocoaError.fileWriteVolumeReadOnly.rawValue),
                 (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)), (NSPOSIXErrorDomain, Int(EROFS)):
                return "You don’t have permission to save in \(place). Choose another place."
            case (NSCocoaErrorDomain, CocoaError.fileNoSuchFile.rawValue), (NSPOSIXErrorDomain, Int(ENOENT)), (NSPOSIXErrorDomain, Int(ENXIO)):
                return "\(place.prefix(1).uppercased() + place.dropFirst()) isn’t available anymore. Choose another place."
            default:
                error = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return nil
    }
}

struct ExportUnfinished: LocalizedError {
    let title: String

    var errorDescription: String? { "“\(Memo.abbreviated(title, to: 40))” is still being exported" }
    var recoverySuggestion: String? { "Memos stays open so that the export can finish. To quit without it, quit again." }
}

struct LeftOutPictures: LocalizedError {
    let descriptions: [String]

    var errorDescription: String? {
        descriptions.count == 1 ? "A picture was left out" : "\(descriptions.count) pictures were left out"
    }

    var recoverySuggestion: String? {
        let named = descriptions.filter { !$0.isEmpty }
        var parts = named.prefix(3).map { "“\(Memo.abbreviated($0, to: 40))”" }
        let others = descriptions.count - parts.count
        if others > 0 {
            parts.append(parts.isEmpty ? (others == 1 ? "A picture with no description" : "\(others) pictures with no description")
                : others == 1 ? "1 other picture" : "\(others) other pictures")
        }
        let list = parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return "\(list) couldn’t be read. The rest of the memo is complete."
    }
}
