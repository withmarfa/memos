import Foundation
import Testing
@testable import Memos

@Suite struct ImageTypeTests {
    @Test func theBytesSayWhatTheyAre() {
        #expect(ImageType(sniffing: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == .png)
        #expect(ImageType(sniffing: Data([0xFF, 0xD8, 0xFF, 0xE0])) == .jpeg)
        #expect(ImageType(sniffing: Data("GIF89a".utf8)) == .gif)
        #expect(ImageType(sniffing: Data("RIFF\u{0}\u{0}\u{0}\u{0}WEBP".utf8)) == .webp)
    }

    @Test func anythingElseIsNotAnImage() {
        #expect(ImageType(sniffing: Data("not an image".utf8)) == nil)
        #expect(ImageType(sniffing: Data()) == nil)
        // A TIFF is an image, but not one the store keeps as it stands.
        #expect(ImageType(sniffing: Data([0x49, 0x49, 0x2A, 0x00])) == nil)
    }
}

@Suite struct ImageReferenceTests {
    private let hash = String(repeating: "a", count: 64)

    @Test func onlyThisStoresOwnPathsAreTaken() {
        #expect(ImageReference.isOurs("images/\(hash).png"))
        #expect(ImageReference.isOurs("images/\(hash).jpg"))
        #expect(!ImageReference.isOurs("images/../../secrets.png"))
        #expect(!ImageReference.isOurs("images/shot.png"))
        #expect(!ImageReference.isOurs("https://example.com/shot.png"))
        #expect(!ImageReference.isOurs("images/\(hash).exe"))
        #expect(!ImageReference.isOurs("images/\(String(repeating: "A", count: 64)).png"))
    }

    @Test func referencesAreReadOutOfTheMarkdown() {
        let markdown = """
        # A memo

        ![](images/\(hash).png)
        ![Sized|400](images/\(hash).jpg)
        ![Elsewhere](https://example.com/shot.png)
        ![Elsewhere](https://example.com/images/\(hash).webp)
        [Only a link](images/\(hash).gif)
        """
        #expect(ImageReference.references(in: markdown) == ["images/\(hash).png", "images/\(hash).jpg", "images/\(hash).gif"])
    }

    @Test(arguments: [
        (#"![Photo \[1\].png](PATH)"#, "Photo [1].png"),
        ("![Photo [1].png](PATH)", "Photo [1].png"),
        (#"![Open \[ only](PATH)"#, "Open [ only"),
        ("![Open [ only](PATH)", "Open [ only"),
        (#"![Ends in \\](PATH)"#, #"Ends in \"#),
        (#"![\\\]](PATH)"#, #"\]"#),
        ("![Two\\\nlines](PATH)", "Two\\\nlines"),
        ("![](PATH)", ""),
        (#"![a\*b \_c\_ C:\d|300](PATH)"#, #"a*b _c_ C:\d"#),
        (#"| ![Cell\|300](PATH) | b |"#, "Cell"),
        (#"![Sea \[2\]](PATH "A \"title\" [x] (y)")"#, "Sea [2]"),
        (#"![Sea \[2\]](<PATH>)"#, "Sea [2]"),
        (#"![Sea \[2\]]( <PATH> 'Title' )"#, "Sea [2]"),
        (#"[![Sea \[2\]](PATH)](https://example.com)"#, "Sea [2]"),
        (#"![not a picture] then ![Sea \[2\]](PATH)"#, "Sea [2]"),
    ])
    func aPictureIsFoundWhateverItsDescriptionHolds(markdown: String, description: String) {
        let path = "images/\(hash).png"
        #expect(ImageReference.pictures(in: markdown.replacing("PATH", with: path)) == [ImageReference(path: path, alt: description)])
    }

    @Test func picturesOnOneLineAreEachFound() {
        let paths = ["a", "b", "c"].map { "images/\(String(repeating: $0, count: 64)).png" }
        let line = #"![One \[1\]](\#(paths[0])) ![](\#(paths[1])) and ![Three \\](\#(paths[2]))"#
        #expect(ImageReference.pictures(in: line) == [
            ImageReference(path: paths[0], alt: "One [1]"), ImageReference(path: paths[1]), ImageReference(path: paths[2], alt: #"Three \"#),
        ])
    }

    @Test(arguments: [
        "Type `![` to add a picture.", "![Open [ only](https://example.com/a.png)", "![", "[![", "![[a] ",
        String(repeating: "![", count: 20_000), String(repeating: "![[a] ", count: 5_000),
    ])
    func noTextBeforeAPictureHidesIt(text: String) {
        let paths = ["a", "b", "c"].map { "images/\(String(repeating: $0, count: 64)).png" }
        let markdown = "\(text)\n\n![One](\(paths[0]))\n\n![](\(paths[1])) [link](https://example.com) ![Three](\(paths[2]))\n"
        #expect(ImageReference.pictures(in: markdown) == [
            ImageReference(path: paths[0], alt: "One"), ImageReference(path: paths[1]), ImageReference(path: paths[2], alt: "Three"),
        ])
    }

    @Test func aLinkToAPictureHasNoDescription() {
        let paths = ["a", "b"].map { "images/\(String(repeating: $0, count: 64)).png" }
        #expect(ImageReference.pictures(in: "![One](\(paths[0])) and [a link](\(paths[1]))") == [
            ImageReference(path: paths[0], alt: "One"), ImageReference(path: paths[1]),
        ])
    }
}

@Suite struct FolderImageStoreTests {
    private func store() throws -> (FolderImageStore, URL) {
        let folder = try temporaryFolder()
        return (FolderImageStore(besideStoreAt: folder.appending(path: "store.json")), folder)
    }

    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x2A])

    @Test func theSameBytesAreKeptOnce() async throws {
        let (images, folder) = try store()
        defer { discard(folder) }
        let first = try await images.save(png)
        let second = try await images.save(png)
        #expect(first.path == second.path)
        let held = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "images").path)
        #expect(held.count == 1)
        #expect(first.path.hasPrefix("images/"))
        #expect(first.path.hasSuffix(".png"))
    }

    @Test func whatIsNotAnImageIsRefused() async throws {
        let (images, folder) = try store()
        defer { discard(folder) }
        await #expect(throws: ImageStoreError.self) { try await images.save(Data("plain text".utf8)) }
    }

    @Test func anImageNoMemoRefersToGoes() async throws {
        let (images, folder) = try store()
        defer { discard(folder) }
        let kept = try await images.save(png)
        let dropped = try await images.save(Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01]))
        await images.removeOrphans(keeping: [kept.path])
        #expect(await images.url(for: kept.path).map { FileManager.default.fileExists(atPath: $0.path) } == true)
        #expect(await images.url(for: dropped.path).map { FileManager.default.fileExists(atPath: $0.path) } == false)
    }

    @Test func aPathFromSomewhereElseHasNoPlaceInTheFolder() async throws {
        let (images, folder) = try store()
        defer { discard(folder) }
        #expect(await images.url(for: "images/../store.json") == nil)
        #expect(await images.url(for: "/etc/passwd") == nil)
    }
}
