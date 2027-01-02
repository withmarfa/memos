import AppKit
import Foundation
@testable import Memos

func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

func discard(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
}

@MainActor
final class FakeEditor: Editing {
    var diagnostics: EditorDiagnostics?
    var diagnosticData = Data("{}".utf8)
    var diagnosticError: (any Error)?
    var duringDiagnosticReport: (() -> Void)?
    func diagnosticReport() async throws -> Data {
        duringDiagnosticReport?()
        if let diagnosticError { throw diagnosticError }
        return diagnosticData
    }
    var caret = CaretState()
    var counts: EditorCounts?
    var searchState = EditorSearchState()
    var findInset = 0.0
    var searchDirections: [Int] = []
    var allowsFocus = true
    var documentID = ""
    private(set) var focusCount = 0
    var onChanged: (String) -> Void = { _ in }
    var onOpenLink: (URL) -> Void = { _ in }
    var onCopy: (String) -> Void = { _ in }
    var onWarning: (String) -> Void = { _ in }
    var onRefusal: (String) -> Void = { _ in }
    var onEditRefused: (String) -> Void = { _ in }
    var onDropFiles: ([URL], CGPoint) -> Void = { _, _ in }
    var accentOverride: NSColor?
    var textSize = TextSize.medium.points
    var slashCommands = false
    var preferences = EditorPreferences()
    var keymap: [String: [String]] = [:]
    let contentView = NSView()

    private(set) var text = ""
    private(set) var loaded: [String] = []
    private(set) var reloaded: [String] = []
    private(set) var generation = 0
    private(set) var inserted: [ImageReference] = []

    func typeWithoutReporting(_ markdown: String) { text = markdown }

    func type(_ markdown: String) {
        text = markdown
        onChanged(markdown)
    }

    func load(_ markdown: String) {
        generation += 1
        text = markdown
        loaded.append(markdown)
    }

    func reload(_ markdown: String) {
        generation += 1
        text = markdown
        reloaded.append(markdown)
    }

    func format(_ command: FormatCommand, argument: String?) {}
    func moveBlock(up: Bool) {}
    func releaseFocus() {}
    func prepareFocus() {}
    func cancelPreparedFocus() {}
    private(set) var focusedAtStart = false
    func focus(atStart: Bool) {
        guard allowsFocus else { return }
        focusCount += 1
        focusedAtStart = atStart
    }
    private(set) var searches: [String] = []
    func find(_ text: String, direction: Int) { searches.append(text); searchDirections.append(direction) }
    func setFindInset(_ height: Double) { findInset = height }
    func insertPaths(_ paths: [String], at point: CGPoint) {}

    func insertImages(_ references: [ImageReference], at point: CGPoint?) {
        inserted.append(contentsOf: references)
    }

    var snapshotError: (any Error)?
    var duringRebind: (() -> Void)?
    var beforeRefresh: (() -> Void)?
    var afterRefresh: (() -> Void)?
    func snapshot() async throws -> String {
        if let snapshotError { throw snapshotError }
        return text
    }
    func rebind(to nextDocumentID: String) async throws -> String {
        let source = try await snapshot()
        documentID = nextDocumentID
        generation += 1
        duringRebind?()
        return source
    }
    func refresh(_ markdown: String, documentID nextDocumentID: String, expecting source: String) async throws -> EditorRefresh {
        beforeRefresh?()
        let live = try await snapshot()
        guard live == source else { return .edited(live) }
        documentID = nextDocumentID
        reload(markdown)
        afterRefresh?()
        return .applied
    }
    func table(_ command: String) {}
    func sortTable(order: String, numeric: Bool) {}
    func setSourceMode(_ source: Bool) { caret.sourceMode = source }
    func undo() {}
    func redo() {}
    func replace(_ search: String, with replacement: String, all: Bool) {}
    var printError: (any Error)?
    func printDocument() async throws { if let printError { throw printError } }
    func portable() async throws -> PortableMemo {
        PortableMemo(markdown: try await snapshot().replacing("<br />\n", with: ""), text: plainTextOutput)
    }
    var plainTextOutput = ""
    var pdfOutput = PDFExport()
    var duringExport: (() async throws -> Void)?
    func writePDF(to url: URL) async throws -> PDFExport {
        try await duringExport?()
        try Data("%PDF \(text)".utf8).write(to: url)
        return pdfOutput
    }
    func pasteAsPlainText(_ value: String) { type(text + value) }
}

actor FakeImageStore: ImageStore {
    private(set) var held: [String: Data] = [:]

    func save(_ data: Data) throws -> ImageReference {
        guard let type = ImageType(sniffing: data) else { throw ImageStoreError.unsupported }
        let path = "\(ImageReference.folder)/\(String(format: "%064x", data.count)).\(type.fileExtension)"
        held[path] = data
        return ImageReference(path: path)
    }

    func url(for path: String) -> URL? { nil }

    func removeOrphans(keeping used: Set<String>) {
        held = held.filter { used.contains($0.key) }
    }
}
