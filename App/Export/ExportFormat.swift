import UniformTypeIdentifiers

enum ExportFormat: String, CaseIterable, Sendable {
    case pdf, markdown, plainText

    static let summary = "PDF, Markdown or plain text"
    static let folderExplanation = "The memo and its pictures are saved together in a folder."

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .plainText: "Plain Text"
        }
    }

    // The sandbox lets the app write only what the save panel names, so Markdown with pictures is one folder.
    func contentType(withPictures: Bool) -> UTType {
        switch self {
        case .pdf: .pdf
        case .markdown: withPictures ? .folder : UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
        case .plainText: .plainText
        }
    }
}

struct ExportRequest {
    let title: String
    let hasPictures: Bool
    let format: ExportFormat

    var name: String { Memo.fileStem(for: title) }
}

struct ExportChoice {
    let url: URL
    let format: ExportFormat
}
