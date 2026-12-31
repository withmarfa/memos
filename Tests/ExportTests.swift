import AppKit
import Foundation
import Testing
@testable import Memos

@MainActor
@Suite struct ExportTests {
    private let folder: URL
    private let images: FolderImageStore
    private let defaults: UserDefaults
    private let suite = "export-\(UUID().uuidString)"

    init() throws {
        folder = try temporaryFolder()
        images = FolderImageStore(besideStoreAt: folder.appending(path: "library/store.json"))
        defaults = UserDefaults(suiteName: suite)!
    }

    private func finish() {
        discard(folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func picture(_ tail: UInt8) async throws -> ImageReference {
        try await images.save(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, tail]))
    }

    private struct Fixture {
        let model: AppModel
        let store: ChangeableStore
        let editor: FakeEditor
        let alerts: Alerts
    }

    @MainActor
    private final class Alerts {
        var errors: [any Error] = []
        var words: [String] { errors.map { [($0 as? LocalizedError)?.errorDescription, ($0 as? LocalizedError)?.recoverySuggestion].compactMap(\.self).joined(separator: ". ") } }
    }

    private func open(_ markdown: String, images: (any ImageStore)? = nil, copyText: @escaping @MainActor (String) -> Void = { _ in }) async -> Fixture {
        let images = images ?? self.images
        let store = ChangeableStore([Memo(id: UUID(), markdown: markdown, favorite: false, createdAt: .now, updatedAt: .now)])
        let editor = FakeEditor()
        let alerts = Alerts()
        let model = AppModel(store: store, images: images, defaults: defaults, editor: editor, presentError: { alerts.errors.append($0) }, copyText: copyText)
        await model.start()
        return Fixture(model: model, store: store, editor: editor, alerts: alerts)
    }

    private func contents(_ url: URL) throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: url.path).sorted() }

    @Test func markdownWithoutPicturesIsOneFileOfTheTextOnScreen() async throws {
        defer { finish() }
        let memo = await open("# Plan\n")
        memo.editor.typeWithoutReporting("# Plan\n\nNot saved yet\n")
        let url = folder.appending(path: "Plan.md")
        memo.model.chooseExport = { request in
            #expect(!request.hasPictures)
            #expect(request.name == "Plan")
            return ExportChoice(url: url, format: .markdown)
        }
        await memo.model.export()
        #expect(try String(contentsOf: url, encoding: .utf8) == "# Plan\n\nNot saved yet\n")
        #expect(memo.alerts.errors.isEmpty)
        #expect(memo.editor.focusCount == 1)
    }

    @Test func blankLinesLeaveAsEmptyLinesAndTheSavedMemoKeepsItsOwn() async throws {
        defer { finish() }
        let saved = "One\n\n<br />\n\nTwo\n", left = "One\n\n\nTwo\n"
        var copied: [String] = []
        let memo = await open(saved, copyText: { copied.append($0) })
        let url = folder.appending(path: "One.md")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        #expect(try String(contentsOf: url, encoding: .utf8) == left)
        let shared = try #require(try await memo.model.fileToShare())
        defer { discard(shared.deletingLastPathComponent()) }
        #expect(try String(contentsOf: shared, encoding: .utf8) == left)
        await memo.model.copyAsMarkdown()
        #expect(copied == [left])
        await memo.model.flush()
        #expect(await memo.store.list(matching: nil).map(\.markdown) == [saved])
        #expect(memo.alerts.words.isEmpty)
    }

    @Test func markdownWithPicturesIsAFolderHoldingEachPictureOnce() async throws {
        defer { finish() }
        let one = try await picture(1), two = try await picture(2)
        let text = "Trip\n\n![Sea](\(one.path))\n\n![Photo \\[1\\].png](\(two.path))\n\n![Sea|300](\(one.path))\n"
        let memo = await open(text)
        let url = folder.appending(path: "Trip")
        memo.model.chooseExport = { request in
            #expect(request.hasPictures)
            return ExportChoice(url: url, format: .markdown)
        }
        await memo.model.export()
        #expect(memo.alerts.words.isEmpty)
        #expect(try contents(url) == (["Trip.md", "images"] + [one.path, two.path]).sorted())
        #expect(try String(contentsOf: url.appending(path: "Trip.md"), encoding: .utf8) == text)
    }

    @Test func anExistingFolderIsAddedToAndOnlyItsMarkdownReplaced() async throws {
        defer { finish() }
        let one = try await picture(1)
        let url = folder.appending(path: "Trip")
        try FileManager.default.createDirectory(at: url.appending(path: "images"), withIntermediateDirectories: true)
        for (path, text) in ["Trip.md": "old", "Other.md": "mine", "images/mine.png": "mine", one.path: "already here"] {
            try Data(text.utf8).write(to: url.appending(path: path))
        }
        let memo = await open("Trip\n\n![](\(one.path))\n")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        func text(_ path: String) throws -> String { try String(contentsOf: url.appending(path: path), encoding: .utf8) }
        #expect(try text("Trip.md") == "Trip\n\n![](\(one.path))\n")
        #expect(try text("Other.md") == "mine")
        #expect(try text("images/mine.png") == "mine")
        #expect(try text(one.path) == "already here")
    }

    @Test func aFailedAdditionTakesBackOnlyWhatItAdded() async throws {
        defer { finish() }
        let one = try await picture(1)
        let url = folder.appending(path: "Trip")
        // A folder where the Markdown goes makes the last write fail.
        try FileManager.default.createDirectory(at: url.appending(path: "Trip.md/keep"), withIntermediateDirectories: true)
        let memo = await open("Trip\n\n![](\(one.path))\n")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        #expect(memo.alerts.errors.count == 1)
        #expect(try contents(url) == ["Trip.md", "Trip.md/keep"])
    }

    @Test func aFileWhereTheFolderGoesIsLeftWhole() async throws {
        defer { finish() }
        let one = try await picture(1)
        let url = folder.appending(path: "Trip")
        try Data("mine".utf8).write(to: url)
        let memo = await open("Trip\n\n![](\(one.path))\n")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        #expect(memo.alerts.words == ["“Trip” wasn’t exported. A file named “Trip” is where the folder needs to go. Choose another name or place."])
        #expect(try String(contentsOf: url, encoding: .utf8) == "mine")
    }

    @Test(arguments: ExportFormat.allCases)
    func aFolderThatCantBeWrittenIsSaidAndLeftAsItWas(format: ExportFormat) async throws {
        defer { finish() }
        let locked = folder.appending(path: "Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        for text in ["Trip\n", "Trip\n\n![](\(try await picture(1).path))\n"] {
            let memo = await open(text)
            memo.model.chooseExport = { _ in ExportChoice(url: locked.appending(path: "Trip"), format: format) }
            await memo.model.export()
            #expect(memo.alerts.words == ["“Trip” wasn’t exported. You don’t have permission to save in “Locked”. Choose another place."])
            #expect(try contents(locked).isEmpty)
        }
    }

    @Test func aPlaceThatIsGoneIsSaid() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        memo.model.chooseExport = { _ in ExportChoice(url: self.folder.appending(path: "Ejected/Trip.txt"), format: .plainText) }
        await memo.model.export()
        #expect(memo.alerts.words == ["“Trip” wasn’t exported. “Ejected” isn’t available anymore. Choose another place."])
    }

    @Test func aPictureThatCantBeReadIsNamedAndTheRestExported() async throws {
        defer { finish() }
        let kept = try await picture(1)
        func missing(_ digit: String) -> String { "images/\(String(repeating: digit, count: 64)).png" }
        let memo = await open("Trip\n\n![](\(kept.path))\n\n![Sun\\*set \\[1\\]|300](\(missing("a")))\n\n![](\(missing("b")))\n")
        let url = folder.appending(path: "Trip")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        #expect(memo.alerts.words == ["2 pictures were left out. “Sun*set [1]” and 1 other picture couldn’t be read. The rest of the memo is complete."])
        #expect(try contents(url) == ["Trip.md", "images", kept.path])
    }

    @Test func plainTextEndsInOneLineBreak() async throws {
        defer { finish() }
        let url = folder.appending(path: "Trip.txt")
        for (given, written) in ["Trip\n• One\n\n\n": "Trip\n• One\n", "": "\n", "Café 🇵🇹": "Café 🇵🇹\n"] {
            let memo = await open("Trip\n")
            memo.editor.plainTextOutput = given
            memo.model.chooseExport = { _ in ExportChoice(url: url, format: .plainText) }
            await memo.model.export()
            #expect(try Data(contentsOf: url) == Data(written.utf8))
        }
    }

    @Test func aPDFThatLeftSomethingOutSaysSo() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        memo.editor.pdfOutput = PDFExport(missingImages: [""], warnings: ["The diagram’s source is shown instead."])
        let url = folder.appending(path: "Trip.pdf")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .pdf) }
        await memo.model.export()
        #expect(memo.alerts.words == ["The diagram’s source is shown instead.", "A picture was left out. A picture with no description couldn’t be read. The rest of the memo is complete."])
        #expect(try String(contentsOf: url, encoding: .utf8) == "%PDF Trip\n")
    }

    @Test(arguments: ExportFormat.allCases)
    func anotherMemoOpenedBehindThePanelIsNeverMixedIn(format: ExportFormat) async throws {
        defer { finish() }
        let memo = await open("First\n")
        memo.editor.plainTextOutput = "First"
        let other = await memo.store.create(markdown: "Second\n")
        let url = folder.appending(path: "out")
        memo.model.chooseExport = { _ in
            await memo.model.open(other.id)
            return ExportChoice(url: url, format: format)
        }
        await memo.model.export()
        #expect(memo.model.current?.id == other.id)
        if format != .pdf {
            #expect(try String(contentsOf: url, encoding: .utf8) == "First\n")
        } else {
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(memo.alerts.words == ["“First” wasn’t exported. Another memo opened before you saved. Open this memo again, then export it."])
        }
    }

    @Test(arguments: ExportFormat.allCases)
    func theSameMemoUnderANewIDIsStillExported(format: ExportFormat) async throws {
        defer { finish() }
        let memo = await open("First\n")
        memo.editor.plainTextOutput = "First"
        let id = try #require(memo.model.current?.id), new = UUID()
        let url = folder.appending(path: "out")
        memo.model.chooseExport = { _ in
            await memo.model.followMovedIDs([id: new])
            return ExportChoice(url: url, format: format)
        }
        await memo.model.export()
        #expect(memo.model.current?.id == new)
        #expect(memo.alerts.words.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8).hasSuffix("First\n"))
    }

    @Test(arguments: ChangeableStore.Recovery.allCases)
    func aMemoKeptApartBehindThePanelIsStillExported(recovery: ChangeableStore.Recovery) async throws {
        defer { finish() }
        let memo = await open("First\n")
        let id = try #require(memo.model.current?.id)
        let url = folder.appending(path: "out")
        memo.model.chooseExport = { _ in
            await memo.store.failNextUpdate(recovery)
            memo.editor.type("First, edited\n")
            await memo.model.flush()
            return ExportChoice(url: url, format: .pdf)
        }
        await memo.model.export()
        #expect(memo.model.current?.id != id)
        #expect(memo.alerts.words.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == "%PDF First, edited\n")
    }

    // Holds whatever waits on it until the test opens it.
    @MainActor
    private final class Gate {
        private(set) var reached = false
        private var isOpen = false
        func open() { isOpen = true }
        func pass() async {
            reached = true
            while !isOpen { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func wait() async { while !reached { try? await Task.sleep(for: .milliseconds(5)) } }
    }

    private struct GatedImages: ImageStore {
        let store: FolderImageStore
        let gate: Gate
        func save(_ data: Data) async throws -> ImageReference { try await store.save(data) }
        func url(for path: String) async -> URL? {
            await gate.pass()
            return await store.url(for: path)
        }
        func removeOrphans(keeping used: Set<String>) async {}
    }

    private func beginExport(_ format: ExportFormat, to url: URL, gate: Gate, failing: Bool = false) async throws -> (memo: Fixture, export: Task<Void, Never>) {
        let memo = await open("Trip\n\n![](\(try await picture(1).path))\n", images: GatedImages(store: images, gate: gate))
        memo.editor.duringExport = {
            await gate.pass()
            if failing { throw MemoEditorError.unavailable }
        }
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: format) }
        let export = Task { await memo.model.export() }
        await gate.wait()
        return (memo, export)
    }

    // Plain text is written in one step, which leaves Quit nothing to wait for.
    @Test(arguments: [ExportFormat.pdf, .markdown])
    func quitWaitsForAnExportUnderWay(format: ExportFormat) async throws {
        defer { finish() }
        let gate = Gate()
        let url = folder.appending(path: "Trip")
        let (memo, export) = try await beginExport(format, to: url, gate: gate)
        memo.editor.type("Trip, edited\n")
        var answer: Bool?
        let quit = Task { answer = await memo.model.readyToQuit() }
        while await memo.store.list(matching: nil).first?.markdown != "Trip, edited\n" { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(answer == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        memo.editor.type("Trip, edited while quitting\n")
        gate.open()
        await quit.value
        #expect(answer == true)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(await memo.store.list(matching: nil).first?.markdown == "Trip, edited while quitting\n")
        #expect(memo.alerts.words.isEmpty)
        await export.value
    }

    @Test(arguments: [ExportFormat.pdf, .markdown])
    func anExportThatFailsWhileQuittingSaysWhyAndKeepsTheAppOpen(format: ExportFormat) async throws {
        defer { finish() }
        let gate = Gate()
        let (memo, export) = try await beginExport(format, to: folder.appending(path: "Ejected/Trip"), gate: gate)
        let quit = Task { await memo.model.readyToQuit() }
        try await Task.sleep(for: .milliseconds(100))
        gate.open()
        #expect(await quit.value == false)
        #expect(memo.alerts.words == ["“Trip” wasn’t exported. “Ejected” isn’t available anymore. Choose another place."])
        await export.value
        #expect(await memo.model.readyToQuit())
    }

    @Test func quitGivesUpOnAnExportThatNeverEndsAndSaysSo() async throws {
        defer { finish() }
        let gate = Gate()
        let (memo, export) = try await beginExport(.pdf, to: folder.appending(path: "Trip.pdf"), gate: gate)
        memo.model.exportPatience = .milliseconds(100)
        #expect(await memo.model.readyToQuit() == false)
        #expect(memo.alerts.words == ["“Trip” is still being exported. Memos stays open so that the export can finish. To quit without it, quit again."])
        #expect(await memo.model.readyToQuit())
        #expect(memo.alerts.errors.count == 1)
        gate.open()
        await export.value
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Trip.pdf").path))
    }

    @Test func quitDoesNotWaitForAPanelNobodyAnswered() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        var answer: Bool?
        memo.model.chooseExport = { _ in
            answer = await memo.model.readyToQuit()
            return nil
        }
        await memo.model.export()
        #expect(answer == true)
    }

    @Test func quitIsRefusedAtOnceWhenTheMemoCantBeSaved() async throws {
        defer { finish() }
        let gate = Gate()
        let (memo, export) = try await beginExport(.pdf, to: folder.appending(path: "Trip.pdf"), gate: gate)
        memo.editor.snapshotError = MemoEditorError.unavailable
        #expect(await memo.model.readyToQuit() == false)
        gate.open()
        await export.value
    }

    @Test func theMemoHasTheKeyboardAfterPrinting() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        await memo.model.printMemo()
        #expect(memo.editor.focusCount == 1)
        memo.editor.printError = MemoEditorError.documentChanged
        await memo.model.printMemo()
        #expect(memo.editor.focusCount == 2)
        #expect(memo.alerts.words == ["Your memo changed. Try again."])
    }

    @Test func cancellingWritesAndSaysNothing() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        let before = try contents(folder)
        memo.model.chooseExport = { _ in nil }
        await memo.model.export()
        #expect(memo.alerts.errors.isEmpty)
        #expect(try contents(folder) == before)
        #expect(memo.editor.focusCount == 1)
        #expect(defaults.string(forKey: "exportFormat") == nil)
    }

    @Test func oneExportRunsAtATime() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        var asked = 0
        memo.model.chooseExport = { _ in
            asked += 1
            await memo.model.export()
            return nil
        }
        await memo.model.export()
        #expect(asked == 1)
        await memo.model.export()
        #expect(asked == 2)
    }

    @Test func thePanelStartsOnPDFThenOnTheFormatUsedLast() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        var offered: [ExportFormat] = []
        memo.model.chooseExport = { request in
            offered.append(request.format)
            return ExportChoice(url: self.folder.appending(path: "Trip.txt"), format: .plainText)
        }
        await memo.model.export()
        await memo.model.export()
        #expect(offered == [.pdf, .plainText])
    }

    @Test func aMemoWithPicturesIsSharedAsOneZipOfItsFolder() async throws {
        defer { finish() }
        let one = try await picture(1)
        let memo = await open("Trip: a/b 🏖️\n\n![](\(one.path))\n")
        let zip = try #require(try await memo.model.fileToShare())
        defer { discard(zip.deletingLastPathComponent()) }
        #expect(zip.lastPathComponent == "Trip- a-b 🏖️.zip")
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        let out = folder.appending(path: "out")
        unzip.arguments = ["-x", "-k", zip.path, out.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(try contents(out) == ["Trip- a-b 🏖️", "Trip- a-b 🏖️/Trip- a-b 🏖️.md", "Trip- a-b 🏖️/images", "Trip- a-b 🏖️/\(one.path)"])
    }

    @Test func aMemoWithoutPicturesIsSharedAsMarkdown() async throws {
        defer { finish() }
        let memo = await open("Trip\n")
        memo.editor.typeWithoutReporting("Trip, still typing\n")
        let url = try #require(try await memo.model.fileToShare())
        defer { discard(url.deletingLastPathComponent()) }
        #expect(url.lastPathComponent == "Trip, still typing.md")
        #expect(try String(contentsOf: url, encoding: .utf8) == "Trip, still typing\n")
    }

    @Test func thePanelNamesTheFileAndSaysWhenItMakesAFolder() {
        let plain = ExportPanel(ExportRequest(title: "Plan 2.0", hasPictures: false, format: .pdf))
        #expect(plain.panel.nameFieldStringValue == "Plan 2.0.pdf")
        #expect(plain.message(for: .markdown) == "Export “Plan 2.0”")
        let pictures = ExportPanel(ExportRequest(title: "Trip", hasPictures: true, format: .markdown))
        #expect(pictures.panel.nameFieldStringValue == "Trip")
        #expect(pictures.panel.currentContentType == ExportFormat.markdown.contentType(withPictures: true))
        #expect(pictures.panel.message == "The memo and its pictures are saved together in a folder.")
        #expect(pictures.message(for: .pdf) == "Export “Trip”")
    }

    @Test func aFullDiskIsSaid() {
        let error = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue,
                            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])
        #expect(ExportFailure(title: "Trip", cause: error).recoverySuggestion == "There isn’t enough space on the disk. Free up some space, or choose another disk.")
    }

    @Test func aFolderThatCantBeAddedToIsTheOneNamed() async throws {
        defer { finish() }
        let url = folder.appending(path: "Trip")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) }
        let memo = await open("Trip\n\n![](\(try await picture(1).path))\n")
        memo.model.chooseExport = { _ in ExportChoice(url: url, format: .markdown) }
        await memo.model.export()
        #expect(memo.alerts.words == ["“Trip” wasn’t exported. You don’t have permission to save in “Trip”. Choose another place."])
    }

    @Test func aFailedWriteNeverShowsAStoredName() {
        let stored = "\(String(repeating: "a", count: 64)).png"
        let error = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [
            NSFilePathErrorKey: "/Volumes/Disk/Trip/images/\(stored)", NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EIO)),
        ])
        #expect(error.localizedDescription.contains(stored))
        #expect(ExportFailure(title: "Trip", cause: error, destination: URL(filePath: "/Volumes/Disk/Trip")).recoverySuggestion
            == "The file couldn’t be saved in “Disk”. Try again, or choose another place.")
    }

    @Test func searchFindsCommandsByMeaning() async {
        defer { finish() }
        let model = await open("Trip\n").model
        func found(_ query: String) -> [String] { model.filteredPaletteItems(query).map(\.id) }
        #expect(found("export") == ["export", "copy", "share"])
        #expect(found("share") == ["share"])
        #expect(found("pdf") == ["export", "print"])
        #expect(found("Markdown") == ["copy", "export"])
        #expect(found("save") == ["export"])
        #expect(found("PRINT") == ["print"])
        #expect(found("copy as") == ["copy"])
        #expect(found("arkdown").isEmpty)
        #expect(found("p") == ["print", "sidePane", "export"])
        #expect(model.filteredPaletteItems(" ").count == model.paletteItems.count)
    }
}
