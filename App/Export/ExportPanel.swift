import AppKit
import UniformTypeIdentifiers

@MainActor
final class ExportPanel: NSObject, NSOpenSavePanelDelegate {
    private let request: ExportRequest
    let panel = NSSavePanel()

    init(_ request: ExportRequest) {
        self.request = request
        super.init()
        panel.delegate = self
        panel.allowedContentTypes = ExportFormat.allCases.map(type)
        panel.showsContentTypes = true
        panel.nameFieldStringValue = [request.name, type(of: request.format).preferredFilenameExtension].compactMap(\.self).joined(separator: ".")
        // After the name: a name without an extension, as a folder has, sets the first type.
        panel.currentContentType = type(of: request.format)
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.showsTagField = false
        // A panel that opens without a message has no room for one set later.
        panel.message = message(for: request.format)
    }

    func choose(in window: NSWindow) async -> ExportChoice? {
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return nil }
        return ExportChoice(url: url, format: panel.currentContentType.flatMap(format) ?? request.format)
    }

    func message(for format: ExportFormat) -> String {
        format == .markdown && request.hasPictures
            ? ExportFormat.folderExplanation : "Export “\(Memo.abbreviated(request.title, to: 40))”"
    }

    private func type(of format: ExportFormat) -> UTType { format.contentType(withPictures: request.hasPictures) }

    private func format(for type: UTType) -> ExportFormat? {
        ExportFormat.allCases.first { self.type(of: $0) == type }
    }

    func panel(_ sender: Any, displayNameFor type: UTType) -> String? { format(for: type)?.title }

    func panel(_ sender: Any, didSelect type: UTType?) {
        guard let format = type.flatMap(format) else { return }
        panel.message = message(for: format)
    }
}
