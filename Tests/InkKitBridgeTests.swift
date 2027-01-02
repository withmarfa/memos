import AppKit
import SwiftUI
import Testing
import PDFKit
@testable import Memos

@MainActor
@Suite(.serialized, .opensWindows)
struct InkKitBridgeTests {
    @Test func wrappedCaretAndSelectionUseTheBundledEditorAtMemoLineHeight() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 400, height: 500),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        let paragraph = String(repeating: "A wrapped memo keeps its caret and selection beside the text. ", count: 5)
        let source = paragraph + "\r\n\r\nUnclosed [[ beside [[Valid note|Readable label]] and [a link](https://example.com).\r\n"
        editor.load(source)
        #expect(try await editor.snapshot() == source)
        editor.focus()
        func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        try key("\u{F700}", code: 126, modifiers: .command)
        try key("\u{F703}", code: 124)
        try key("\u{F701}", code: 125)
        let caretCheck = """
        (() => {
          const p = document.querySelector('.ProseMirror p');
          const s = getSelection();
          const bar = document.querySelector('.inkkit-caret');
          if (!p || !s?.isCollapsed || s.focusNode?.nodeType !== 3 || !bar) return false;
          const r = document.createRange();
          r.setStart(s.focusNode, s.focusOffset); r.setEnd(s.focusNode, s.focusOffset + 1);
          const text = r.getBoundingClientRect();
          r.setStart(p.firstChild, 0); r.setEnd(p.firstChild, 1);
          const first = r.getBoundingClientRect();
          const b = bar.getBoundingClientRect();
          const style = getComputedStyle(p);
          return Math.abs(parseFloat(style.lineHeight) / parseFloat(style.fontSize) - 1.55) < .01
            && text.top > first.top + 10 && getComputedStyle(bar).display !== 'none'
            && Math.abs(b.top - text.top) <= 1 && Math.abs(b.bottom - text.bottom) <= 1;
        })()
        """
        for _ in 0..<100 {
            if try await editor.webView.evaluateJavaScript(caretCheck) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.webView.evaluateJavaScript(caretCheck) as? Bool == true)
        try key("\u{F701}", code: 125, modifiers: .shift)
        try key("\u{F701}", code: 125, modifiers: .shift)
        let selectionCheck = """
        (() => {
          const s = getSelection();
          if (s.isCollapsed || s.toString().length <= 20) return false;
          const text = [...s.getRangeAt(0).getClientRects()].filter(r => r.width > 0);
          const bars = [...document.querySelectorAll('.inkkit-selection-layer > div')].map(n => n.getBoundingClientRect());
          const height = parseFloat(getComputedStyle(document.querySelector('.ProseMirror p')).lineHeight);
          return bars.length >= 3 && bars.length === text.length && bars.every(b =>
            Math.abs(b.height - height) <= 1 && text.some(t =>
              Math.abs((b.top + b.bottom) / 2 - (t.top + t.bottom) / 2) <= 1
              && Math.abs(b.left - t.left) <= 1 && Math.abs(b.right - t.right) <= 1));
        })()
        """
        for _ in 0..<100 {
            if try await editor.webView.evaluateJavaScript(selectionCheck) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.webView.evaluateJavaScript(selectionCheck) as? Bool == true)
        // Memos has no wiki-link adapter: both bracket sequences remain readable literal text.
        #expect(try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').textContent.includes('Unclosed [[ beside [[Valid note|Readable label]]')") as? Bool == true)
        #expect(try await editor.snapshot() == source)
        editor.load(source)
        #expect(try await editor.snapshot() == source)
    }

    @Test func creatingMemoFromFindRestoresNativeAndDOMFocus() async throws {
        let name = "find-new-memo-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = ChangeableStore([])
        _ = await store.create(markdown: "Garden one. Garden two.\n")
        let editor = EditorController(images: FakeImageStore())
        let model = AppModel(store: store, images: FakeImageStore(), defaults: defaults, editor: editor)
        let panel = MemoPanel(content: MainView().environment(model), restoresFrame: false)
        model.attach(panel)
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        panel.makeKeyAndOrderFront(nil)
        await model.start()
        _ = try await editor.snapshot()
        model.overlay = .find
        model.showingReplacement = true
        panel.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        await model.newMemo()
        let initialKey = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: "b", charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11))
        panel.sendEvent(initialKey)
        _ = try await editor.snapshot()
        panel.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        let focus = try await editor.webView.evaluateJavaScript("({active:document.activeElement?.outerHTML,focused:document.hasFocus()})")
        Attachment.record(String(describing: focus), named: "New memo focus")
        #expect(editor.webView.ownsFirstResponder(in: panel))
        #expect(try await editor.webView.evaluateJavaScript("document.activeElement?.classList.contains('ProseMirror')") as? Bool == true)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        panel.sendEvent(event)
        for _ in 0..<100 {
            if try await editor.snapshot().contains("a") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.snapshot().contains("ba"))
    }

    @Test func keysTypedRightAfterReturnInBrowseReachTheStartOfTheChosenMemo() async throws {
        let name = "browse-return-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let chosen = Memo(id: UUID(), markdown: "Chosen memo\n\nBody\n", favorite: false, createdAt: .now, updatedAt: .now)
        let store = ChangeableStore([Memo(id: UUID(), markdown: "Open memo\n", favorite: false, createdAt: .now, updatedAt: .now), chosen])
        let editor = EditorController(images: FakeImageStore())
        let model = AppModel(store: store, images: FakeImageStore(), defaults: defaults, editor: editor)
        let panel = MemoPanel(content: MainView().environment(model), restoresFrame: false)
        model.attach(panel)
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        panel.makeKeyAndOrderFront(nil)
        await model.start()
        _ = try await editor.snapshot()
        func press(_ characters: String, _ keyCode: UInt16, held: Bool = false) throws {
            panel.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: held, keyCode: keyCode
            )))
        }
        model.toggle(.browse)
        try await waitUntil { await MainActor.run { (panel.firstResponder as? NSTextView)?.delegate is OverlayTextField } }
        try await Task.sleep(for: .milliseconds(200))
        try press("\u{F701}", 125)
        try press("\r", 36)
        try press("\r", 36, held: true)
        try press("b", 11)
        try await waitUntil { await MainActor.run { model.current?.id == chosen.id && editor.webView.ownsFirstResponder(in: panel) } }
        try press("\r", 36, held: true)
        try press("c", 8)
        try press("d", 2)
        try press("d", 2, held: true)
        try await waitUntil { try await editor.snapshot().contains("dd") }
        let typed = try await editor.snapshot()
        #expect(typed == "bcddChosen memo\n\nBody\n")
    }

    private func press(_ letter: String, _ keyCode: UInt16, in window: NSWindow) throws {
        window.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: letter,
            charactersIgnoringModifiers: letter, isARepeat: false, keyCode: keyCode
        )))
    }

    private func keyWindow(showing editor: EditorController, _ text: String) async throws -> NSWindow {
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 600),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        window.makeKeyAndOrderFront(nil)
        editor.documentID = "memo"
        editor.load(text)
        _ = try await editor.snapshot()
        return window
    }

    @Test func keysTypedBeforeThePageFirstLoadsReachTheMemo() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 600),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        editor.documentID = "memo"
        editor.load("First\n")
        editor.focus(atStart: true)
        try press("a", 0, in: window)
        try await waitUntil { try await editor.snapshot().contains("a") }
        #expect(try await editor.snapshot() == "aFirst\n")
    }

    // Where a test makes the web view first responder, it does what WebKit does by itself once the page has the focus.
    @Test func keysHeldWhileAMemoLoadsStayAheadOfNewerOnes() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = try await keyWindow(showing: editor, "First\n")
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        editor.load("Second\n")
        editor.focus(atStart: true)
        try press("a", 0, in: window)
        while !editor.isReady { await Task.yield() }
        window.makeFirstResponder(editor.webView)
        try press("b", 11, in: window)
        try await waitUntil { try await editor.snapshot().contains("b") }
        #expect(try await editor.snapshot() == "abSecond\n")
    }

    @Test func keysHeldWhileAChangeFromElsewhereIsReadReachTheMemo() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = try await keyWindow(showing: editor, "First\n")
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        let refresh = Task { try await editor.refresh("First\n\nFrom elsewhere\n", documentID: "memo", expecting: "First\n") }
        while editor.isReady { await Task.yield() }
        editor.focus()
        try press("a", 0, in: window)
        window.makeFirstResponder(editor.webView)
        try press("b", 11, in: window)
        _ = try await refresh.value
        try await waitUntil { try await editor.snapshot().contains("ab") }
        #expect(try await editor.snapshot().contains("From elsewhere"))
    }

    @Test func aReloadWhileTheKeyboardIsHandedOverKeepsTheKeys() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = try await keyWindow(showing: editor, "First\n")
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        editor.load("Second\n")
        editor.focus(atStart: true)
        try press("a", 0, in: window)
        while !editor.isReady { await Task.yield() }
        editor.reload("Second, changed\n")
        try press("b", 11, in: window)
        try await waitUntil { try await editor.snapshot().contains("b") }
        #expect(try await editor.snapshot() == "abSecond, changed\n")
    }

    @Test func aFailedEditorHoldsNoKeysOnceItsTextIsClicked() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = try await keyWindow(showing: editor, "First\n")
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        _ = try await editor.webView.evaluateJavaScript("window.editor.snapshot = () => ({ snapshotError: 'lost', message: 'lost' }); true")
        await #expect(throws: MemoEditorError.self) { try await editor.snapshot() }
        editor.focus()
        try press("a", 0, in: window)
        _ = try await editor.webView.evaluateJavaScript("window.editor.focus(1, true); true")
        window.makeFirstResponder(editor.webView)
        try press("b", 11, in: window)
        var shown = false
        for _ in 0..<100 where !shown {
            shown = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').textContent.includes('ab')") as? Bool == true
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(shown)
    }

    private func field(_ name: String, in view: NSView) -> OverlayTextField? {
        if let field = view as? OverlayTextField, field.placeholderString == name { return field }
        return view.subviews.lazy.compactMap { field(name, in: $0) }.first
    }

    // Events wait in the queue while the app is busy, so each is handled before the next screen update.
    @Test func clicksOnAFindBarThatIsStillOpeningNeverReachTheMemo() async throws {
        let name = "find-clicks-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let text = "First\n\nSecond\n\nThird\n"
        let store = ChangeableStore([Memo(id: UUID(), markdown: text, favorite: false, createdAt: .now, updatedAt: .now)])
        let editor = EditorController(images: FakeImageStore())
        let model = AppModel(store: store, images: FakeImageStore(), defaults: defaults, editor: editor)
        let panel = MemoPanel(content: MainView().environment(model), restoresFrame: false)
        model.attach(panel)
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }
        panel.makeKeyAndOrderFront(nil)
        await model.start()
        _ = try await editor.snapshot()
        let content = try #require(panel.contentView)
        func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
        }
        func queue(clicks: [NSPoint], then letter: String) throws {
            for point in clicks {
                NSApp.postEvent(try mouse(.leftMouseDown, at: point), atStart: false)
                NSApp.postEvent(try mouse(.leftMouseUp, at: point), atStart: false)
            }
            NSApp.postEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: letter,
                charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 6
            )), atStart: false)
        }
        func center(_ name: String) throws -> NSPoint {
            let field = try #require(field(name, in: content))
            return field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
        }

        model.overlay = .find
        model.showingReplacement = true
        try await waitUntil { await MainActor.run { field("Find", in: content) != nil && field("Replace with", in: content) != nil } }
        try await Task.sleep(for: .milliseconds(300))
        let find = try center("Find")
        let replace = try center("Replace with")
        let width = try #require(field("Find", in: content)).bounds.width
        let arrow = NSPoint(x: find.x - width / 2 - 30, y: find.y)
        func expectNoClickThrough(from bottom: CGFloat, _ state: String) {
            // Few columns, because the tests running beside this one wait for the main actor.
            for x in stride(from: arrow.x - 6, through: find.x + width / 2 + 100, by: 36) {
                for y in stride(from: bottom - 14, through: find.y + 14, by: 4) {
                    let hit = content.hitTest(content.superview?.convert(NSPoint(x: x, y: y), from: nil) ?? .zero)
                    #expect(hit !== editor.webView && hit?.isDescendant(of: editor.webView) != true,
                            "\(state) lets a click through at \(x), \(y)")
                }
            }
        }
        expectNoClickThrough(from: replace.y, "The open bar")
        model.dismissOverlay()
        try await waitUntil { await MainActor.run { field("Find", in: content) == nil } }
        _ = try await editor.webView.evaluateJavaScript("""
        window.memoClicks = 0;
        document.addEventListener('mousedown', () => { window.memoClicks += 1 }, true);
        true
        """)
        model.overlay = .find
        try queue(clicks: [find], then: "f")
        try await waitUntil { await MainActor.run { model.findText == "f" } }
        try queue(clicks: [arrow, replace], then: "r")
        try await waitUntil { await MainActor.run { model.replacementText == "r" } }
        #expect(model.findText == "f")

        // The arrow's own click opens the row, and nothing has run since.
        model.showingReplacement = false
        try await Task.sleep(for: .milliseconds(300))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.sendEvent(try mouse(type, at: arrow)) }
        #expect(model.showingReplacement)
        expectNoClickThrough(from: replace.y, "The opening row")
        #expect(try await editor.webView.evaluateJavaScript("window.memoClicks") as? Int == 0)
        #expect(try await editor.snapshot() == text)
        model.dismissOverlay()
        try await waitUntil { await MainActor.run { field("Find", in: content) == nil } }
    }

    @Test func fireAndForgetRefusalWarnsWithoutDisablingTheBridgeAndIgnoresStaleWarnings() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "fixture"
        editor.load("Keep this memo\r\n")
        #expect(try await editor.snapshot() == "Keep this memo\r\n")
        var warnings: [String] = []
        editor.onWarning = { warnings.append($0) }
        editor.onRefusal = { warnings.append($0) }
        _ = try await editor.webView.evaluateJavaScript("window.editor.blur = () => ({commandError:'preservation',code:'preservation',message:'PRIVATE exception',generation:1,revision:3,reason:'reopen-mismatch'}); true")
        editor.releaseFocus()
        for _ in 0..<100 where warnings.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(warnings == ["That edit couldn’t be applied. Your previous text is unchanged."])
        #expect(editor.isReady)
        #expect(try await editor.snapshot() == "Keep this memo\r\n")
        editor.receive(.incident(EditorIncident(code: "preservation", generation: 0, revision: 1)))
        #expect(warnings.count == 1)
        // The reply belongs to the outgoing memo even if JavaScript returns it after loading the next.
        editor.releaseFocus()
        editor.documentID = "next"
        editor.load("Next\n")
        #expect(try await editor.snapshot() == "Next\n")
        #expect(warnings.count == 1)
    }

    @Test func diagnosticReportDoesNotUseSnapshotAndCanRetainARefusedCommand() async throws {
        let name = "native-diagnostics-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let folder = try temporaryFolder()
        defer { defaults.removePersistentDomain(forName: name); discard(folder) }
        let diagnostics = EditorDiagnostics(defaults: defaults, incidentURL: folder.appending(path: "incident.json"))
        diagnostics.setEnabled(true)
        let editor = EditorController(images: FakeImageStore())
        editor.diagnostics = diagnostics
        editor.documentID = "PRIVATE memo identity"
        editor.load("PRIVATE memo contents\r\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.snapshot = () => ({snapshotError:'composition',message:'PRIVATE composition'}); true")
        let report = try await editor.diagnosticReport()
        let encoded = String(decoding: report, as: UTF8.self)
        #expect(encoded.contains("schemaVersion"))
        #expect(!encoded.contains("PRIVATE"))
        editor.receive(.incident(EditorIncident(code: "preservation", reason: "reopen-mismatch", generation: 1, revision: 3)))
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: folder.appending(path: "incident.json").path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(diagnostics.report()?.contains("reopen-mismatch") == true)
        #expect(editor.isReady)
        diagnostics.reset()
    }

    @Test func blockMovementFollowsCaretAndIgnoresQueuedMoveAfterMemoSwitch() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 600),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        editor.documentID = "moving"
        let source = "First\n\nSecond\n"
        editor.load(source)
        #expect(try await editor.snapshot() == source)
        editor.focus()
        #expect(editor.webView.ownsFirstResponder(in: NSApp.keyWindow))
        _ = try await editor.webView.evaluateJavaScript("window.editor.find('Second', 1)")
        for _ in 0..<200 {
            if editor.caret.commands["moveBlockUp"] == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(editor.caret.commands["moveBlockUp"] == true)
        editor.moveBlock(up: true)
        for _ in 0..<200 {
            if try await editor.snapshot() == "Second\n\nFirst\n" { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.snapshot() == "Second\n\nFirst\n")
        for _ in 0..<200 {
            if editor.caret.commands["moveBlockDown"] == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        editor.moveBlock(up: false)
        for _ in 0..<200 {
            if try await editor.snapshot() == source { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.snapshot() == source)

        // A queued menu action must not land in the memo loaded before its task runs.
        for _ in 0..<200 {
            if editor.caret.commands["moveBlockUp"] == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(editor.caret.commands["moveBlockUp"] == true)
        _ = try await editor.webView.evaluateJavaScript("""
        window.moveAttempts = [];
        const move = window.editor.moveBlock;
        window.editor.moveBlock = (...args) => { window.moveAttempts.push(args); return move(...args) };
        true
        """)
        editor.moveBlock(up: true)
        editor.documentID = "next"
        let next = "Next first\n\nNext second\n"
        editor.load(next)
        #expect(try await editor.snapshot() == next)
        // The facade also rejects stale generations, so unchanged text alone cannot prove native cancellation.
        let attempts = try await editor.webView.evaluateJavaScript("window.moveAttempts.length") as? Int
        #expect(attempts == 0)
    }

    private final class ReadingPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    @Test func selectingTheCurrentMemoReleasesFocusAndCancelsPendingComposition() async throws {
        let suite = "memo-reading-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "floating")
        defer { defaults.removePersistentDomain(forName: suite) }
        let memo = Memo(id: UUID(), markdown: "Existing memo", favorite: false, createdAt: .now, updatedAt: .now)
        let library = ChangeableStore([memo])
        let editor = EditorController(images: FakeImageStore())
        let model = AppModel(store: library, images: FakeImageStore(), defaults: defaults, editor: editor)
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 600),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        let other = ReadingPanel(contentRect: NSRect(x: 650, y: 100, width: 250, height: 200),
                                 styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil); window.contentView = nil; window.close()
            other.orderOut(nil); other.close()
        }
        model.attach(window)
        window.makeKeyAndOrderFront(nil)
        await model.start()
        _ = try await editor.snapshot()
        editor.focus()
        _ = try await editor.snapshot()
        other.makeKeyAndOrderFront(nil)
        #expect(other.isKeyWindow)
        await model.open(memo.id)
        #expect(window.isKeyWindow)
        #expect(window.firstResponder !== editor.webView)
        let reading = try await editor.webView.evaluateJavaScript("document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true") as? Bool
        #expect(reading == false)
        await model.newMemo()
        let created = try #require(model.current?.id)
        await model.open(created)
        _ = try await editor.snapshot()
        let cancelled = try await editor.webView.evaluateJavaScript("document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true") as? Bool
        #expect(cancelled == false)
    }

    @Test func loadingMemoLeavesSearchFocusedAndComposeExplicitlyFocuses() async throws {
        let editor = EditorController(images: FakeImageStore())
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 500, height: 600),
                              styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        let content = NSView(frame: window.contentLayoutRect)
        window.contentView = content
        editor.webView.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
        content.addSubview(editor.webView)
        let search = NSTextField(frame: NSRect(x: 20, y: 520, width: 250, height: 28))
        content.addSubview(search)
        window.makeKeyAndOrderFront(nil)
        #expect(window.isKeyWindow)
        #expect(window.makeFirstResponder(search))
        editor.documentID = "reading"
        editor.load("# Read without a caret\n\nMemo body")
        _ = try await editor.snapshot()
        #expect(window.firstResponder === search.currentEditor())
        editor.releaseFocus()
        #expect(window.firstResponder === search.currentEditor())
        let readingFocus = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(readingFocus == false)

        let other = ReadingPanel(contentRect: NSRect(x: 650, y: 100, width: 250, height: 200),
                                 styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.orderOut(nil); other.close() }
        other.makeKeyAndOrderFront(nil)
        #expect(other.isKeyWindow)
        #expect(!window.isKeyWindow)
        editor.documentID = "background-reading"
        editor.load("Background update")
        _ = try await editor.snapshot()
        #expect(other.isKeyWindow)
        #expect(!window.isKeyWindow)
        window.makeKeyAndOrderFront(nil)
        #expect(window.isKeyWindow)

        editor.documentID = "compose"
        editor.load("")
        editor.focus()
        editor.reload("")
        _ = try await editor.snapshot()
        let composeFocus = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(composeFocus == true)
        editor.releaseFocus()
        #expect(window.firstResponder !== editor.webView)
        let nativeReading = try await editor.webView.evaluateJavaScript("document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true") as? Bool
        #expect(nativeReading == false)
        editor.focus()
        _ = try await editor.snapshot()
        let refocused = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(refocused == true)
        let outline = try await editor.webView.evaluateJavaScript("""
        (() => {
          const style = getComputedStyle(document.querySelector('.ProseMirror'));
          return {style: style.outlineStyle, width: style.outlineWidth};
        })()
        """) as? [String: String]
        #expect(outline?["style"] == "none" || outline?["width"] == "0px")
        editor.reload("Edited memo")
        _ = try await editor.snapshot()
        let reloadFocus = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(reloadFocus == true)
        editor.documentID = "another-reading"
        editor.load("Another memo")
        _ = try await editor.snapshot()
        let nextFocus = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(nextFocus == false)
        editor.documentID = "cancelled-compose"
        editor.load("")
        editor.focus()
        editor.releaseFocus()
        _ = try await editor.snapshot()
        let cancelledCompose = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(cancelledCompose == false)
        editor.documentID = "blocked-compose"
        editor.load("")
        editor.focus()
        editor.allowsFocus = false
        _ = try await editor.snapshot()
        editor.allowsFocus = true
        window.makeFirstResponder(search)
        editor.reload("Background refresh")
        _ = try await editor.snapshot()
        #expect(window.firstResponder !== editor.webView)
        let blockedCompose = try await editor.webView.evaluateJavaScript(
            "document.activeElement?.matches('.ProseMirror, .inkkit-plain') === true"
        ) as? Bool
        #expect(blockedCompose == false)
        editor.documentID = "inactive-compose"
        editor.load("")
        editor.focus()
        other.makeKeyAndOrderFront(nil)
        _ = try await editor.snapshot()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(search)
        editor.reload("Another refresh")
        _ = try await editor.snapshot()
        #expect(window.firstResponder !== editor.webView)

    }

    @Test func hostLayoutRetainsTextSizePaddingAndViewportHitArea() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.webView.frame = NSRect(x: 0, y: 0, width: 500, height: 600)
        editor.documentID = "layout"
        editor.load("# Short heading\n\nShort `code` memo\n")
        _ = try await editor.snapshot()
        for size in [15, 21] {
            let value = try await editor.webView.callAsyncJavaScript("""
            window.editor.setTextSize(size);
            const editable = document.querySelector('.ProseMirror');
            const style = getComputedStyle(editable);
            const rect = editable.getBoundingClientRect();
            const hit = document.elementFromPoint(250, 450);
            return {font: parseFloat(style.fontSize), line: parseFloat(style.lineHeight),
              top: parseFloat(style.paddingTop), inline: parseFloat(style.paddingLeft),
              bottom: parseFloat(style.paddingBottom), height: rect.height,
              heading: parseFloat(getComputedStyle(editable.querySelector('h1')).fontSize),
              code: parseFloat(getComputedStyle(editable.querySelector('code')).fontSize),
              spacing: parseFloat(getComputedStyle(editable.querySelector('p')).marginBottom),
              editableHit: hit === editable || editable.contains(hit)};
            """, arguments: ["size": size], in: nil, contentWorld: .page) as? [String: Any]
            #expect(value?["font"] as? Double == Double(size))
            #expect(abs((value?["line"] as? Double ?? 0) - Double(size) * 1.55) < 0.01)
            #expect(abs((value?["heading"] as? Double ?? 0) - Double(size) * 1.733) < 0.01)
            #expect(abs((value?["code"] as? Double ?? 0) - Double(size) * 0.88) < 0.01)
            #expect(abs((value?["spacing"] as? Double ?? 0) - Double(size) * 0.667) < 0.01)
            #expect(value?["top"] as? Double == 24)
            #expect(value?["inline"] as? Double == 24)
            #expect(value?["bottom"] as? Double == 96)
            #expect((value?["height"] as? Double ?? 0) >= 600)
            #expect(value?["editableHit"] as? Bool == true)
        }
    }

    @Test func sourceReplacementSharesHistoryAndRetainsScopeAcrossExternalReload() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "source"
        let original = "__Bold__\r\n\r\n<!-- private -->\r\n"
        editor.load(original)
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.setEditingMode('source', 1); window.editor.replace('private', '$& literal', 1)")
        #expect(try await editor.snapshot() == original.replacingOccurrences(of: "private", with: "$& literal"))
        _ = try await editor.webView.evaluateJavaScript("window.editor.setEditingMode('formatted', 1); window.editor.undo(1)")
        #expect(try await editor.snapshot() == original)
        editor.reload("External\n")
        #expect(try await editor.snapshot() == "External\n")
        let rejected = try await editor.webView.evaluateJavaScript("window.editor.replaceAll('External', 'Wrong', 1)") as? [String: Any]
        #expect(rejected?["commandError"] as? String == "stale-document")
        let stalePaste = try await editor.webView.evaluateJavaScript("window.editor.pasteAsPlainText('Wrong', 1)") as? [String: Any]
        #expect(stalePaste?["commandError"] as? String == "stale-document")
        #expect(try await editor.snapshot() == "External\n")
        let staleTable = try await editor.webView.evaluateJavaScript("window.editor.table('insert', null, 1)") as? [String: Any]
        #expect(staleTable?["commandError"] as? String == "stale-document")
        editor.table("insert")
        editor.documentID = "next"
        editor.load("Next\n")
        _ = try await editor.snapshot()
        let state = try await editor.webView.evaluateJavaScript("window.editor.undo(3)") as? Bool
        #expect(state == false)
    }

    @Test func anInactiveEditorWindowDoesNotOwnSettingsFieldHistory() throws {
        let memoWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let settingsWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let editorView = NSTextView()
        let field = NSTextView()
        memoWindow.contentView = editorView
        settingsWindow.contentView = field
        #expect(memoWindow.makeFirstResponder(editorView))
        #expect(settingsWindow.makeFirstResponder(field))
        #expect(editorView.ownsFirstResponder(in: memoWindow))
        #expect(!editorView.ownsFirstResponder(in: settingsWindow))
        #expect(!editorView.ownsFirstResponder(in: nil))
    }

    @Test func nativePrintOperationSavesTheCompleteFrozenDocumentAsPDF() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let reference = try await images.save(makePNG())
        let editor = EditorController(images: images)
        editor.documentID = "native-print"
        let source = "# Printed heading\n\n**Body text**\n\n| Name | Value |\n| --- | --- |\n| Table cell | 42 |\n\n![Local](\(reference.path))\n\n<!-- private-comment -->\n\n" + Array(repeating: "A complete paragraph with readable content.", count: 80).joined(separator: "\n\n") + "\n\nLast printed paragraph."
        editor.load(source)
        _ = try await editor.snapshot()
        let value = try await editor.webView.callAsyncJavaScript("return await window.editor.printable(1)", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        #expect(value?["snapshotError"] == nil)
        #expect(value?["message"] == nil)
        let html = try #require(value?["html"] as? String)
        #expect(html.contains("data:image/png;base64,"))
        let renderer = MemoPrintRenderer()
        try await renderer.load(html)
        let file = folder.appending(path: "print.pdf")
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        let operation = renderer.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        #expect(await renderer.run(operation))
        Attachment.record(try Data(contentsOf: file), named: "native-print.pdf")
        let pdf = try #require(PDFDocument(url: file))
        #expect(pdf.pageCount > 1)
        let text = try #require(pdf.string)
        #expect(text.contains("Printed heading"))
        #expect(text.contains("Body text"))
        #expect(text.contains("Table cell"))
        #expect(text.contains("Last printed paragraph."))
        #expect(!text.contains("private-comment"))
        #expect(try await editor.snapshot() == source)
    }

    @Test func anExportedPDFKeepsLinksAndPagesAndNamesAMissingPicture() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let kept = try await images.save(makePNG())
        let damaged = try await images.save(makePNG().prefix(60))
        let editor = EditorController(images: images)
        editor.documentID = "pdf"
        let gone = "images/\(String(repeating: "a", count: 64)).png"
        let source = "# Trip\n\nA [link](https://example.com/a_b?x=1&y=2).\n\n![Kept](\(kept.path))\n\n![Sunset|300](\(gone))\n\n![](\(gone))\n\n![Damaged](\(damaged.path))\n\n"
            + (1...80).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        editor.load(source)
        let file = folder.appending(path: "Trip.pdf")
        let output = try await editor.writePDF(to: file)
        #expect(output.missingImages == ["Sunset", "", "Damaged"])
        #expect(output.warnings.isEmpty)
        Attachment.record(try Data(contentsOf: file), named: "exported.pdf")
        let pdf = try #require(PDFDocument(url: file))
        let pages = (0..<pdf.pageCount).compactMap(pdf.page)
        #expect(pages.count > 1)
        #expect(pages.allSatisfy { !($0.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        #expect(pages.allSatisfy { $0.bounds(for: .mediaBox).size == NSPrintInfo.shared.paperSize })
        #expect(pages.flatMap(\.annotations).compactMap(\.url).contains(URL(string: "https://example.com/a_b?x=1&y=2")!))
        let text = try #require(pdf.string)
        #expect(text.contains("[Sunset: image unavailable]"))
        #expect(text.contains("Paragraph 80."))
        #expect(try await editor.snapshot() == source)
    }

    private func show(_ editor: EditorController) -> NSWindow {
        let window = ReadingPanel(contentRect: NSRect(x: 100, y: 100, width: 400, height: 500),
                                  styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor.webView
        window.makeKeyAndOrderFront(nil)
        return window
    }

    @Test(arguments: ["copy", "cut", "print"], [true, false])
    func whatRunsBesideAPDFTakesItsOwnPictures(operation: String, readable: Bool) async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let picture = makePhoto(3000, 100)
        let references = [try await images.save(picture), try await images.save(makePNG())]
        if !readable { discard(try #require(await images.url(for: references[1].path))) }
        let editor = EditorController(images: images)
        let window = show(editor)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        var warnings: [String] = []
        editor.onWarning = { warnings.append($0) }
        editor.onEditRefused = { warnings.append($0) }
        let source = "Before\n\n![One](\(references[0].path))\n\n![Two](\(references[1].path))\n\nAfter\n"
        editor.load(source)
        _ = try await editor.snapshot()
        editor.focus()
        editor.webView.selectAll(nil)
        // InkKit takes the selection from a later selectionchange event.
        try await Task.sleep(for: .milliseconds(300))
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let before = pasteboard.changeCount
        let output = try #require(try await editor.webView.callAsyncJavaScript("""
        const first = window.editor.printable(1, true)
        const printed = operation === 'print' ? window.editor.printable(1) : undefined
        if (operation !== 'print')
          document.querySelector('.ProseMirror').dispatchEvent(new ClipboardEvent(operation, { bubbles: true, cancelable: true }))
        const pdfs = await Promise.all([first, window.editor.printable(1, true)])
        const print = await printed
        return { printError: print?.snapshotError ?? '', printHTML: print?.html ?? '',
                 pdfs: pdfs.map(pdf => pdf.snapshotError ?? pdf.warnings.map(warning => warning.description).join()) }
        """, arguments: ["operation": operation], in: nil, contentWorld: .page) as? [String: Any])
        let whole = picture.base64EncodedString()
        if operation == "print" {
            #expect((output["printHTML"] as? String)?.contains(whole) == readable)
            #expect(output["printError"] as? String == (readable ? "" : "image-unavailable"))
            #expect(output["pdfs"] as? [String] == (readable ? ["", ""] : ["Two", "Two"]))
        } else if operation == "cut", !readable {
            for _ in 0..<100 where warnings.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            #expect(warnings.count == 1)
            #expect(pasteboard.changeCount == before)
        } else {
            for _ in 0..<200 where pasteboard.changeCount == before { try await Task.sleep(for: .milliseconds(20)) }
            let rich = try NSAttributedString(data: #require(pasteboard.data(forType: .rtfd)), options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
            var copied: [Data] = []
            rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
                if let bytes = (value as? NSTextAttachment)?.fileWrapper?.regularFileContents { copied.append(bytes) }
            }
            #expect(copied.count == (readable ? 2 : 1))
            #expect(copied.first == picture)
            #expect(warnings.count == (readable ? 0 : 1))
        }
        var left = try await editor.snapshot()
        for _ in 0..<100 where operation == "cut" && readable && left.contains("![") {
            try await Task.sleep(for: .milliseconds(20))
            left = try await editor.snapshot()
        }
        if operation == "cut", readable { #expect(!left.contains("![")) } else { #expect(left == source) }
    }

    @Test func aPDFIsMadeWhileThePersonTypes() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        var source = "Start\n"
        for _ in 0..<10 { source += "\n![Photo \\[1\\].png](\(try await images.save(makePhoto(4000, 3000)).path))\n" }
        let editor = EditorController(images: images)
        // A page nobody can see runs its timers once a second.
        let window = show(editor)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        editor.documentID = "typing"
        editor.load(source)
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("""
        window.typed = 0; window.typing = setInterval(() => { window.typed += 1; window.editor.pasteAsPlainText('x') }, 40); true
        """)
        let file = folder.appending(path: "Typing.pdf")
        let output = try await editor.writePDF(to: file)
        let typed = try await editor.webView.evaluateJavaScript("clearInterval(window.typing); window.typed") as? Int
        #expect(try #require(typed) > 10)
        #expect(output.missingImages.isEmpty)
        #expect(try #require(PDFDocument(url: file)).pageCount > 1)
        #expect(try await editor.snapshot().contains("xxxxxxxxxx"))
    }

    @Test func aPDFIsFinishedWholeWhenItsMemoMovesOrAnotherOpens() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = HeldImageStore(FolderImageStore(besideStoreAt: folder.appending(path: "store.json")))
        let source = "Moving\n\n![One](\(try await images.save(makePhoto(3000, 2000)).path))\n\n![Two](\(try await images.save(makePNG()).path))\n"
        let file = folder.appending(path: "Moving.pdf")
        for change in ["new ID", "another memo", "a page that failed"] {
            let editor = EditorController(images: images)
            editor.documentID = "old"
            editor.load(source)
            _ = try await editor.snapshot()
            // Once the memo has drawn its pictures, only the PDF asks for them.
            _ = try await editor.webView.callAsyncJavaScript("await Promise.all([...document.images].map(image => image.decode()))", arguments: [:], in: nil, contentWorld: .page)
            await images.hold()
            let making = Task { try await editor.writePDF(to: file) }
            while await !images.asked { try await Task.sleep(for: .milliseconds(5)) }
            switch change {
            case "new ID": _ = try await editor.rebind(to: "new")
            case "another memo":
                editor.documentID = "other"
                editor.load("Another\n")
                #expect(try await editor.snapshot() == "Another\n")
            default:
                _ = try await editor.webView.evaluateJavaScript("window.editor.load = () => { throw new Error('broken') }; true")
                editor.load("Another\n")
                await #expect(throws: (any Error).self) { try await editor.snapshot() }
            }
            await images.release()
            #expect(try await making.value.missingImages.isEmpty)
            let text = try #require(PDFDocument(url: file)?.string)
            #expect(text.contains("Moving"))
            #expect(!text.contains("Another"))
            try FileManager.default.removeItem(at: file)
        }
    }

    @Test func aPDFAskedForJustBeforeAnotherMemoOpensIsNotMade() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "first"
        editor.load("First\n")
        _ = try await editor.snapshot()
        let file = folder.appending(path: "First.pdf")
        let making = Task { try await editor.writePDF(to: file) }
        // Lets the export ask the page, which can't answer before this test waits again.
        await Task.yield()
        editor.documentID = "other"
        editor.load("Another\n")
        do {
            _ = try await making.value
            Issue.record("exported a memo that had left the screen")
        } catch { #expect(error.localizedDescription == "Your memo changed. Try again.") }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aTableKeepsItsRightBorderOnThePage() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "border"
        editor.load("| a | b |\n| - | - |\n| x | y |\n| x | y |\n")
        let file = folder.appending(path: "Table.pdf")
        _ = try await editor.writePDF(to: file)
        let page = try #require(PDFDocument(url: file)?.page(at: 0))
        let size = page.bounds(for: .mediaBox).size
        let image = page.thumbnail(of: NSSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
        let tiff = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        func inked(_ x: Int, _ y: Int) -> Bool { (bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceGray)?.whiteComponent ?? 1) < 0.9 }
        // The tallest unbroken line in each half: the outer borders of the table.
        func tallest(_ columns: Range<Int>) -> Int {
            columns.map { x in
                var best = 0, run = 0
                for y in 0..<bitmap.pixelsHigh / 3 { run = inked(x, y) ? run + 1 : 0; best = max(best, run) }
                return best
            }.max() ?? 0
        }
        let middle = bitmap.pixelsWide / 2
        let left = tallest(0..<middle - 40), right = tallest(middle + 40..<bitmap.pixelsWide)
        #expect(left > 80)
        #expect(abs(left - right) <= 4)
    }

    @Test func aMemoForOtherAppsHasEmptyLinesAndReadablePlainText() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "text"
        let source = "# Trip\n\n<br />\n\n**Bold** words\n\n- [x] Done\n- Plain\n\n| a | b |\n| - | - |\n| x | y |\n\n![Sunset|300](images/\(String(repeating: "a", count: 64)).png)\n"
        editor.load(source)
        let memo = try await editor.portable()
        #expect(memo.markdown == source.replacing("<br />\n", with: ""))
        #expect(memo.text.hasSuffix("Sunset"))
        #expect(memo.text.contains("Bold words"))
        #expect(!memo.text.contains("**"))
        #expect(memo.text.contains("[x] Done"))
        #expect(memo.text.contains("x\ty"))
        #expect(try await editor.snapshot() == source)
    }

    @Test func aSortThatDoesNotApplyRetainsTheMemo() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "table"
        let source = "| Value |\n| --- |\n| Oops |\n| 12 |\n"
        editor.load(source)
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.find('Oops', 1)")
        let applied = try await editor.webView.evaluateJavaScript("window.editor.table('sortRows', {column: 0, comparison: 'number'}, 1)") as? Bool
        #expect(applied == false)
        #expect(try await editor.snapshot() == source)
    }

    @Test func aNumberSortThatDoesNotApplyTellsThePerson() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "sorting"
        let source = "| Value |\n| --- |\n| Oops |\n| 12 |\n"
        editor.load(source)
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.find('Oops', 1)")
        var warnings: [String] = []
        editor.onWarning = { warnings.append($0) }
        editor.onRefusal = { warnings.append($0) }
        for _ in 0..<200 {
            if !editor.caret.tables.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        var state = editor.caret
        state.tables["sortRows"] = true
        editor.receive(.commandState(state, documentID: "sorting", generation: 1))
        editor.sortTable(order: "ascending", numeric: true)
        for _ in 0..<200 {
            if !warnings.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(warnings == ["Couldn’t sort by number. Every value in that column needs to be a number."])
        #expect(try await editor.snapshot() == source)
    }

    @Test func aRefusedFormatReachesTheWarningPath() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "refused"
        editor.load("Keep this memo\n")
        _ = try await editor.snapshot()
        var warnings: [String] = []
        editor.onWarning = { warnings.append($0) }
        editor.onRefusal = { warnings.append($0) }
        for _ in 0..<200 {
            if !editor.caret.formats.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        var state = editor.caret
        state.formats["link"] = true
        editor.receive(.commandState(state, documentID: "refused", generation: 1))
        editor.format(.link, argument: "javascript:alert(1)")
        for _ in 0..<200 {
            if !warnings.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(warnings == ["The editor couldn’t complete that action. Your text is still open."])
        #expect(try await editor.snapshot() == "Keep this memo\n")
    }

    @Test func refusedDropsReachTheWarningPathWithTheirReason() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "refused"
        let table = "| a | b |\n| - | - |\n| x | y |\n"
        editor.load(table)
        _ = try await editor.snapshot()
        var warnings: [String] = []
        editor.onWarning = { warnings.append($0) }
        editor.onRefusal = { warnings.append($0) }
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionstart', {bubbles: true}))")
        editor.insertPaths(["/Users/a/File.txt"], at: .zero)
        editor.insertImages([ImageReference(path: "images/\(String(repeating: "a", count: 64)).png", alt: "Pic")], at: nil)
        for _ in 0..<200 {
            if warnings.count == 2 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(warnings == ["Finish entering text before trying again.", "Finish entering text before trying again."])
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionend', {bubbles: true}))")
        #expect(try await editor.snapshot() == table)
    }

    @Test func portablePrintKeepsCommentsPrivateAndRejectsMissingImages() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "print"
        editor.load("# Heading\n\n**Body**\n\n<!-- private -->")
        _ = try await editor.snapshot()
        let value = try await editor.webView.callAsyncJavaScript("return await window.editor.printable(1)", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        let html = try #require(value?["html"] as? String)
        #expect(html.contains("<strong>Body</strong>"))
        #expect(!html.contains("private"))
        editor.load("![Missing](images/\(String(repeating: "a", count: 64)).png)")
        let source = try await editor.snapshot()
        let failure = try await editor.webView.callAsyncJavaScript("return await window.editor.printable(2)", arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        #expect(failure?["snapshotError"] as? String == "image-unavailable")
        #expect(try await editor.snapshot() == source)
    }

    @Test func conditionalRefreshRetainsTypingThatArrivesBeforeItsBrowserComparison() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        var reports: [String] = []
        editor.onChanged = { reports.append($0) }
        _ = try await editor.webView.evaluateJavaScript("""
        window.originalRefresh = window.editor.refresh;
        window.editor.refresh = (...args) => {
          window.editor.pasteAsPlainText(' newer');
          const reply = window.originalRefresh(...args);
          webkit.messageHandlers.host.postMessage({type:'changed',markdown:'Older queued prefix',generation:args[0],sequence:reply.sequence});
          return reply;
        }; true
        """)
        let result = try await editor.refresh("External\n", documentID: "original", expecting: "Original\n")
        guard case .edited(let live) = result else { Issue.record("The changed source must prevent replacement."); return }
        #expect(live.contains("Original newer"))
        #expect(editor.documentID == "original")
        #expect(editor.isReady)
        #expect(try await editor.snapshot() == live)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!reports.contains("Older queued prefix"))
        _ = try await editor.webView.evaluateJavaScript("window.editor.refresh = window.originalRefresh; true")
        guard case .applied = try await editor.refresh("External\n", documentID: "next", expecting: live) else {
            Issue.record("An unchanged source must accept the external replacement."); return
        }
        #expect(editor.documentID == "next")
        #expect(try await editor.snapshot() == "External\n")
        editor.receive(.changed("Old scope", generation: 1, sequence: 100))
        #expect(!reports.contains("Old scope"))
    }

    @Test func rejectedConditionalRefreshKeepsTheOldScopeUsable() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionstart', {bubbles: true}))")
        await #expect(throws: MemoEditorError.self) {
            try await editor.refresh("External\n", documentID: "next", expecting: "Original\n")
        }
        #expect(editor.documentID == "original")
        #expect(editor.isReady)
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionend', {bubbles: true}))")
        #expect(try await editor.snapshot() == "Original\n")
    }

    @Test func aRejectedConditionalRefreshReportsTypingBufferedDuringEvaluation() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        var reports: [String] = []
        editor.onChanged = { reports.append($0) }
        _ = try await editor.webView.evaluateJavaScript("""
        window.originalRefresh = window.editor.refresh;
        window.editor.refresh = (...args) => {
          window.editor.pasteAsPlainText(' typed');
          document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionstart', {bubbles: true}));
          return window.originalRefresh(...args);
        }; true
        """)
        await #expect(throws: MemoEditorError.self) {
            try await editor.refresh("External\n", documentID: "next", expecting: "Original\n")
        }
        #expect(editor.documentID == "original")
        #expect(editor.isReady)
        for _ in 0..<100 {
            if reports.contains(where: { $0.contains("Original typed") }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reports.contains(where: { $0.contains("Original typed") }))
        _ = try await editor.webView.evaluateJavaScript("window.editor.refresh = window.originalRefresh; document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionend', {bubbles: true})); true")
        let live = try await editor.snapshot()
        #expect(live.contains("Original typed"))
        guard case .applied = try await editor.refresh("External\n", documentID: "next", expecting: live) else {
            Issue.record("The refresh must be retryable after composition finishes."); return
        }
        #expect(try await editor.snapshot() == "External\n")
    }

    @Test func recoveryRebindKeepsFreshSourceAndRejectsThePreviousScope() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.pasteAsPlainText(' fresh')")
        let live = try await editor.rebind(to: "recovered")
        #expect(live.contains("Original fresh"))
        #expect(editor.documentID == "recovered")
        #expect(editor.isReady)
        #expect(try await editor.snapshot() == live)
        var reported: [String] = []
        editor.onChanged = { reported.append($0) }
        editor.receive(.changed("stale", generation: 1))
        #expect(reported.isEmpty)
        editor.receive(.changed("current", generation: 2))
        #expect(reported == ["current"])
    }

    @Test func rejectedRecoverySnapshotRetainsTheOriginalScope() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionstart', {bubbles: true}))")
        do {
            _ = try await editor.snapshot()
            Issue.record("Text composition must reject a snapshot.")
        } catch MemoEditorError.snapshotRejected(let code, _) {
            #expect(code == "composition")
        }
        await #expect(throws: (any Error).self) { try await editor.rebind(to: "recovered") }
        #expect(editor.documentID == "original")
        #expect(editor.isReady)
        _ = try await editor.webView.evaluateJavaScript("document.querySelector('.ProseMirror').dispatchEvent(new CompositionEvent('compositionend', {bubbles: true}))")
        #expect(try await editor.snapshot() == "Original\n")
    }

    @Test func pendingImageRecoveryRejectionLetsTheOriginalImportComplete() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = SuspendedImageStore(backing: FolderImageStore(besideStoreAt: folder.appending(path: "store.json")))
        let bytes = makePNG().base64EncodedString()
        let editor = EditorController(images: images)
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("""
        window.snapshotDiagnostics = {expected: [], global: []};
        window.originalSnapshot = window.editor.snapshot;
        window.editor.snapshot = (...args) => {
          try { return window.originalSnapshot(...args) }
          catch (error) { window.snapshotDiagnostics.expected.push({code: error.code || '', message: String(error), stack: error.stack || ''}); throw error }
        };
        window.addEventListener('error', event => { window.snapshotDiagnostics.global.push({message: event.message || '', filename: event.filename || '', stack: event.error?.stack || ''}) });
        true
        """)
        _ = try await editor.webView.evaluateJavaScript("window.editor.pasteNative({text:'',generation:1,images:[{bytesBase64:'\(bytes)',mimeType:'image/png'}]})")
        for _ in 0..<200 {
            if await images.isSaving { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(await images.isSaving)
        await #expect(throws: MemoEditorError.self) { try await editor.rebind(to: "recovered") }
        #expect(editor.documentID == "original")
        #expect(editor.isReady)
        do {
            _ = try await editor.snapshot()
            Issue.record("A pending image import must reject a snapshot.")
        } catch MemoEditorError.snapshotRejected(let code, _) {
            #expect(code == "operation-pending")
        }
        await images.complete()
        var live = ""
        var lastError = ""
        for _ in 0..<200 {
            do { live = try await editor.snapshot() } catch { lastError = String(reflecting: error) }
            if live.contains("images/") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let diagnostics = try await editor.webView.evaluateJavaScript("JSON.stringify(window.snapshotDiagnostics)") as? String ?? "No snapshot diagnostics"
        #expect(try await editor.webView.evaluateJavaScript("window.snapshotDiagnostics.global.length") as? Int == 0, "Snapshot diagnostics: \(diagnostics)")
        #expect(live.contains("Original"), "Snapshot diagnostics: \(diagnostics), last error: \(lastError)")
        #expect(live.contains("images/"), "Snapshot diagnostics: \(diagnostics), last error: \(lastError)")
        #expect(try await editor.rebind(to: "recovered") == live)
        #expect(editor.documentID == "recovered")
    }

    @Test func unknownRecoveryResponseFailsExplicitlyInsteadOfRestoringAnOldScope() async throws {
        let images = FakeImageStore()
        let editor = EditorController(images: images)
        let store = ChangeableStore([])
        let memo = await store.create(markdown: "Original\n")
        let suite = "failed-recovery-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(store: store, images: FakeImageStore(), defaults: defaults, editor: editor, presentError: { _ in })
        await model.start()
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("const rebind = window.editor.rebind; window.editor.rebind = (...args) => { rebind(...args); return {} }; true")
        await #expect(throws: MemoEditorError.self) { try await editor.rebind(to: "recovered") }
        #expect(!editor.isReady)
        await #expect(throws: MemoEditorError.self) { try await editor.snapshot() }
        editor.receive(.changed("Should not save against the original memo\n", generation: 2))
        #expect(model.current?.id == memo.id)
        #expect(model.current?.markdown == memo.markdown)
        #expect(!(await model.flush()))
        #expect(await store.get(memo.id)?.markdown == memo.markdown)
        _ = try await editor.webView.evaluateJavaScript("window.rpcResponses = {}; window.editor.imageResponse = (id, value) => { window.rpcResponses.image = value }; window.editor.clipboardResponse = (id, value) => { window.rpcResponses.clipboard = value }; true")
        await editor.imageRequest([
            "requestId": "blocked-image", "action": "import", "documentId": "recovered", "generation": 2,
            "bytesBase64": Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).base64EncodedString(),
        ])
        let pasteboard = NSPasteboard(name: .init("failed-recovery-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("Previous clipboard", forType: .string)
        editor.writeClipboard([
            "requestId": "blocked-clipboard", "documentId": "recovered", "generation": 2,
            "text": "Replacement", "html": "<p>Replacement</p>",
        ], to: pasteboard)
        #expect(await images.held.isEmpty)
        #expect(pasteboard.string(forType: .string) == "Previous clipboard")
        let replies = try #require(try await editor.webView.evaluateJavaScript("window.rpcResponses") as? [String: [String: String]])
        #expect(replies["image"]?["error"] != nil)
        #expect(replies["clipboard"]?["error"] != nil)
    }

    @Test func aNewerLoadWinsOverRecoveryInFlight() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        let recovering = Task { try await editor.rebind(to: "recovered") }
        for _ in 0..<200 where editor.documentID == "original" { await Task.yield() }
        try #require(editor.documentID == "recovered")
        editor.documentID = "newer"
        editor.load("Newer\n")
        await #expect(throws: MemoEditorError.self) { try await recovering.value }
        #expect(try await editor.snapshot() == "Newer\n")
        #expect(editor.documentID == "newer")
        #expect(editor.isReady)
    }

    @Test(arguments: ["destroyed", "unknown"])
    func aFatalPreflightRejectionCannotRestoreAReadyOriginalScope(_ code: String) async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "original"
        editor.load("Original\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.rebind = () => ({rejected:true,snapshotError:'\(code)',message:'Fatal fixture failure',generation:1,documentId:'original'}); true")
        await #expect(throws: MemoEditorError.self) { try await editor.rebind(to: "recovered") }
        #expect(!editor.isReady)
        #expect(editor.documentID == "recovered")
        await #expect(throws: MemoEditorError.self) { try await editor.snapshot() }
    }

    @Test func snapshotsIncludeUnchangedAndImmediatelyEditedSource() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "fixture"
        editor.load("__original__\n\nTail\n")
        #expect(try await editor.snapshot() == "__original__\n\nTail\n")
        _ = try await editor.webView.evaluateJavaScript("window.editor.pasteAsPlainText(' now')")
        #expect(try await editor.snapshot().contains("Tail now"))
    }

    @Test func aRecoverableImageWarningDoesNotDisableSnapshots() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "fixture"
        editor.load("Keep this memo\n")
        _ = try await editor.snapshot()
        var warnings = 0
        editor.onWarning = { _ in warnings += 1 }
        editor.receive(.warning("The image is unavailable."))
        #expect(warnings == 1)
        #expect(editor.isReady)
        #expect(try await editor.snapshot() == "Keep this memo\n")
    }

    @Test func aMissingStoredImageKeepsSnapshotsEditingAndPortableClipboardUsable() async throws {
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let reference = try await images.save(makePNG())
        let file = try #require(await images.url(for: reference.path))
        try FileManager.default.removeItem(at: file)
        let editor = EditorController(images: images)
        editor.documentID = "fixture"
        editor.load("")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.assetEvents = []; document.addEventListener('error', event => { window.assetEvents.push({message: String(event.message || ''), target: event.target.tagName || '', filename: event.filename || ''}) }, true); true")
        let source = "Before\n\n![Missing picture](\(reference.path))\n\nAfter\n"
        editor.load(source)
        _ = try? await editor.snapshot()
        var observed = false
        for _ in 0..<200 {
            observed = (try await editor.webView.evaluateJavaScript("window.assetEvents.some(event => event.target === 'IMG')") as? Bool) == true
            if observed { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let diagnostics = try await editor.webView.evaluateJavaScript("JSON.stringify(window.assetEvents)") as? String ?? "No asset diagnostics"
        #expect(observed, "The missing reference must reach the native image loader: \(diagnostics)")
        #expect(try await editor.snapshot() == source, "Image diagnostics: \(diagnostics)")
        let clipboard = try #require(try await editor.webView.callAsyncJavaScript("return JSON.parse(JSON.stringify(await window.editor.clipboard()))", arguments: [:], in: nil, contentWorld: .page) as? [String: Any])
        let text = try #require(clipboard["text"] as? String)
        let html = try #require(clipboard["html"] as? String)
        #expect(text.contains("Before") && text.contains("Missing picture") && text.contains("After"))
        #expect(html.contains("Missing picture"))
        #expect(!html.contains("memo-image:"))
        let slots = try #require(clipboard["images"] as? [[String: Any]])
        #expect(slots.first?["error"] != nil)
        _ = try await editor.webView.evaluateJavaScript("window.editor.pasteAsPlainText(' more')")
        #expect(try await editor.snapshot().contains("After more"))
        #expect(editor.isReady)
    }

    @Test func rapidLoadsKeepOnlyTheCurrentDocument() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "initial"
        editor.load("Initial\n")
        _ = try await editor.snapshot()
        for index in 0..<20 {
            editor.documentID = "memo-\(index)"
            editor.load("Memo \(index)\n")
        }
        #expect(try await editor.snapshot() == "Memo 19\n")
        #expect(editor.isReady)
    }

    @Test func scriptFailureCannotLookLikeAnUnchangedDocument() async throws {
        let editor = EditorController(images: FakeImageStore())
        editor.documentID = "fixture"
        editor.load("Keep this memo\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("delete window.editor")
        await #expect(throws: (any Error).self) { try await editor.snapshot() }
    }

    @Test func pendingImageImportCannotEnterANewMemo() async throws {
        let images = SuspendedImageStore()
        let editor = EditorController(images: images)
        editor.documentID = "first"
        editor.load("First\n")
        _ = try await editor.snapshot()
        _ = try await editor.webView.evaluateJavaScript("window.editor.pasteNative({text:'',generation:1,images:[{bytesBase64:'iVBORw0KGgo=',mimeType:'image/png'}]})")
        for _ in 0..<200 {
            if await images.isSaving { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await images.isSaving)
        editor.documentID = "second"
        editor.load("Second\n")
        await images.complete()
        for _ in 0..<200 {
            if (try? await editor.snapshot()) == "Second\n" { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await editor.snapshot() == "Second\n")
    }

    @Test func imageAttachmentsStayBetweenTheirSurroundingText() throws {
        let first = makePNG()
        let second = makePNG()
        let item = try MemoClipboard.item(text: "Before First Middle Second After", html: "<p>Before<img src='data:image/png;base64,a' alt='Look > here'>Middle<img src='data:image/png;base64,b' title='Second > image'>After</p>", images: [
            ["bytesBase64": first.base64EncodedString(), "mimeType": "image/png"],
            ["bytesBase64": second.base64EncodedString(), "mimeType": "image/png"],
        ])
        let rtfd = try #require(item.data(forType: .rtfd))
        let rich = try NSAttributedString(data: rtfd, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
        #expect(rich.string.contains("Before\u{FFFC}Middle\u{FFFC}After"))
        var bytes: [Data] = []
        rich.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment, let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents { bytes.append(data) }
        }
        #expect(bytes == [first, second])
    }

    @Test func aFailedClipboardWriteRestoresPreviousRepresentations() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let previous = NSPasteboardItem()
        previous.setString("Keep the clipboard", forType: .string)
        previous.setString("<strong>Keep the clipboard</strong>", forType: .html)
        let image = makePNG()
        previous.setData(image, forType: .png)
        #expect(pasteboard.writeObjects([previous]))
        let next = NSPasteboardItem()
        next.setString("Replacement", forType: .string)
        #expect(throws: (any Error).self) { try MemoClipboard.write(next, to: pasteboard, writing: { _ in false }) }
        #expect(pasteboard.string(forType: .string) == "Keep the clipboard")
        #expect(pasteboard.string(forType: .html) == "<strong>Keep the clipboard</strong>")
        #expect(pasteboard.data(forType: .png) == image)
    }

    @Test func nativeRichImagePasteKeepsSemanticHTMLInsteadOfCocoaHeaders() async throws {
        let bytes = makePNG()
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let hash = try await images.save(bytes).path
        let editor = EditorController(images: images)
        editor.documentID = "fixture"
        editor.load("")
        _ = try await editor.snapshot()
        let second = makePNG()
        let secondHash = try await images.save(second).path
        let html = "<h1>Heading</h1><p><strong>Before</strong> <img alt='Picture' title='First image' src='file:///transport/first.png'> Middle <img alt='Second' src='cid:second'> After</p><table><tr><th>Name</th><th>Value</th></tr><tr><td>Alpha</td><td>42</td></tr></table>"
        let item = try MemoClipboard.item(text: "Heading Before Picture After Name Value Alpha 42", html: html, images: [
            ["bytesBase64": bytes.base64EncodedString(), "mimeType": "image/png"],
            ["bytesBase64": second.base64EncodedString(), "mimeType": "image/png"],
        ])
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))
        var source = ""
        editor.onChanged = { source = $0 }
        #expect(editor.pasteCapturedClipboard(from: pasteboard))
        for _ in 0..<200 {
            if source.contains(hash), source.contains(secondHash) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(source.contains("# Heading"))
        #expect(source.contains("**Before**"))
        #expect(source.contains(hash))
        #expect(source.contains("![Picture](\(hash) \"First image\")"))
        #expect(source.contains("![Second](\(secondHash))"))
        let firstRange = try #require(source.range(of: hash))
        let middleRange = try #require(source.range(of: "Middle"))
        let secondRange = try #require(source.range(of: secondHash))
        #expect(firstRange.lowerBound < middleRange.lowerBound && middleRange.lowerBound < secondRange.lowerBound)
        #expect(!source.contains("file:///transport"))
        #expect(!source.contains("cid:second"))
        #expect(source.range(of: #"\|\s*Alpha\s*\|\s*42\s*\|"#, options: .regularExpression) != nil)
        #expect(!source.contains("<style"))
        #expect(!source.contains("Cocoa HTML Writer"))
        #expect(try Data(contentsOf: try #require(await images.url(for: hash))) == bytes)
        #expect(try Data(contentsOf: try #require(await images.url(for: secondHash))) == second)
    }

    @Test func mismatchedRichAttachmentsDoNotReplaceHTMLSources() throws {
        let html = "<h2>Heading</h2><img src='cid:first' alt='First'><img src='file:///second.png' alt='Second'>"
        let attachments = [["source": "data:image/png;base64,available"]]
        #expect(try MemoClipboard.replacingImageSources(in: html, attachments: attachments) == nil)
        let quoted = "<img alt=\"Use src='preview'\" data-src='hint' src='cid:first' title='Image'>"
        #expect(try MemoClipboard.replacingImageSources(in: quoted, attachments: attachments) == "<img alt=\"Use src='preview'\" data-src='hint' src=\"data:image/png;base64,available\" title='Image'>")
    }

    @Test func rtfdOnlyPasteKeepsEmphasisAndOrderedImageBytesWithoutGeneratedHeaders() async throws {
        let first = makePNG()
        let second = makePNG()
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let hashes = [try await images.save(first).path, try await images.save(second).path]
        let editor = EditorController(images: images)
        editor.documentID = "fixture"
        editor.load("")
        _ = try await editor.snapshot()
        let rich = try MemoClipboard.item(text: "Before Middle After", html: "<p><strong>Before</strong><img src='data:image/png;base64,a'>Middle<img src='data:image/png;base64,b'>After</p>", images: [
            ["bytesBase64": first.base64EncodedString(), "mimeType": "image/png"],
            ["bytesBase64": second.base64EncodedString(), "mimeType": "image/png"],
        ])
        let item = NSPasteboardItem()
        item.setData(try #require(rich.data(forType: .rtfd)), forType: .rtfd)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))
        var source = ""
        editor.onChanged = { source = $0 }
        #expect(editor.pasteCapturedClipboard(from: pasteboard))
        for _ in 0..<200 {
            if hashes.allSatisfy(source.contains) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(source.contains("**Before**"))
        let firstRange = try #require(source.range(of: hashes[0]))
        let middleRange = try #require(source.range(of: "Middle"))
        let secondRange = try #require(source.range(of: hashes[1]))
        let afterRange = try #require(source.range(of: "After"))
        #expect(firstRange.lowerBound < middleRange.lowerBound)
        #expect(middleRange.lowerBound < secondRange.lowerBound)
        #expect(secondRange.lowerBound < afterRange.lowerBound)
        #expect(!source.contains("<style"))
        #expect(!source.contains("Cocoa HTML Writer"))
        #expect(try Data(contentsOf: try #require(await images.url(for: hashes[0]))) == first)
        #expect(try Data(contentsOf: try #require(await images.url(for: hashes[1]))) == second)
    }

    @Test func rtfdTIFFAttachmentBecomesAPortablePNGWithoutLosingText() async throws {
        let png = makePNG()
        let bitmap = try #require(NSBitmapImageRep(data: png))
        let tiff = try #require(bitmap.tiffRepresentation)
        #expect(ImageType(sniffing: tiff) == nil)
        let converted = try #require(MemoClipboard.supportedImage(tiff))
        #expect(converted.type == .png)
        let rich = NSMutableAttributedString(string: "Before\u{FFFC}After")
        let wrapper = FileWrapper(regularFileWithContents: tiff)
        wrapper.preferredFilename = "fixture.tiff"
        rich.replaceCharacters(in: NSRange(location: 6, length: 1), with: NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper)))
        let item = NSPasteboardItem()
        item.setData(try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]), forType: .rtfd)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let reference = try await images.save(converted.bytes).path
        let editor = EditorController(images: images)
        editor.documentID = "fixture"
        editor.load("")
        _ = try await editor.snapshot()
        var source = ""
        editor.onChanged = { source = $0 }
        #expect(editor.pasteCapturedClipboard(from: pasteboard))
        for _ in 0..<200 {
            if source.contains(reference) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(source.contains("Before"))
        #expect(source.contains(reference))
        #expect(source.contains("After"))
        #expect(!source.contains("Cocoa HTML Writer"))
        let stored = try Data(contentsOf: try #require(await images.url(for: reference)))
        #expect(stored == converted.bytes)
        #expect(ImageType(sniffing: stored) == .png)
    }

    @Test(arguments: [
        ["png", "tiff", "file"], ["png", "tiff"], ["png"], ["tiff"], ["file"],
    ])
    func oneScreenshotInsertsOneImage(representations: [String]) async throws {
        let png = makePNG()
        let folder = try temporaryFolder()
        defer { discard(folder) }
        let file = folder.appending(path: "Screenshot.png")
        // Tools re-encode the saved file, so its bytes need not match the clipboard's.
        try makePNG().write(to: file)
        let images = FolderImageStore(besideStoreAt: folder.appending(path: "store.json"))
        let editor = EditorController(images: images)
        editor.documentID = "fixture"
        editor.load("")
        _ = try await editor.snapshot()
        let item = NSPasteboardItem()
        if representations.contains("png") { item.setData(png, forType: .png) }
        if representations.contains("tiff") { item.setData(try #require(NSBitmapImageRep(data: png)?.tiffRepresentation), forType: .tiff) }
        if representations.contains("file") { item.setString(file.absoluteString, forType: .fileURL) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.writeObjects([item]))
        var source = ""
        editor.onChanged = { source = $0 }
        #expect(editor.pasteCapturedClipboard(from: pasteboard))
        for _ in 0..<200 {
            if source.contains("![") { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        // Allow a duplicate insertion to land before counting.
        try await Task.sleep(for: .milliseconds(300))
        #expect(source.components(separatedBy: "![").count - 1 == 1)
    }
}

private actor SuspendedImageStore: ImageStore {
    private var continuation: CheckedContinuation<ImageReference, any Error>?
    private var reference: ImageReference?
    private let backing: (any ImageStore)?
    init(backing: (any ImageStore)? = nil) { self.backing = backing }
    var isSaving: Bool { continuation != nil }
    func save(_ data: Data) async throws -> ImageReference {
        reference = try await backing?.save(data) ?? ImageReference(path: "images/" + String(repeating: "a", count: 64) + ".png")
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func complete() {
        if let reference { continuation?.resume(returning: reference) }
        continuation = nil
        reference = nil
    }
    func url(for path: String) async -> URL? { await backing?.url(for: path) }
    func removeOrphans(keeping used: Set<String>) {}
}

private actor HeldImageStore: ImageStore {
    private let backing: any ImageStore
    private var holding = false
    private(set) var asked = false
    init(_ backing: any ImageStore) { self.backing = backing }
    func hold() { holding = true; asked = false }
    func release() { holding = false }
    func save(_ data: Data) async throws -> ImageReference { try await backing.save(data) }
    func url(for path: String) async -> URL? {
        asked = true
        while holding { try? await Task.sleep(for: .milliseconds(5)) }
        return await backing.url(for: path)
    }
    func removeOrphans(keeping used: Set<String>) {}
}

@MainActor
private func makePhoto(_ width: Int, _ height: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    var random = SystemRandomNumberGenerator()
    let bytes = UnsafeMutableRawBufferPointer(start: bitmap.bitmapData!, count: bitmap.bytesPerRow * height)
    // Noise in blocks, so that it takes the room of a photograph and not more.
    for row in 0..<height {
        if row % 8 == 0 { for column in stride(from: 0, to: bitmap.bytesPerRow, by: 24) { let shade = UInt8.random(in: 0...255, using: &random); for offset in column..<min(column + 24, bitmap.bytesPerRow) { bytes[row * bitmap.bytesPerRow + offset] = shade } } }
        else { memcpy(bitmap.bitmapData! + row * bitmap.bytesPerRow, bitmap.bitmapData! + (row - 1) * bitmap.bytesPerRow, bitmap.bytesPerRow) }
    }
    return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!
}

@MainActor
private func makePNG() -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for index in 0..<(bitmap.bytesPerRow * bitmap.pixelsHigh) { bitmap.bitmapData![index] = index % 4 == 3 ? 255 : .random(in: 0...255) }
    return bitmap.representation(using: .png, properties: [:])!
}
