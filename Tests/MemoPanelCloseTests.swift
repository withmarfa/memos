import AppKit
import SwiftUI
import Testing
@testable import Memos

@MainActor
@Suite(.serialized, .opensWindows)
struct MemoPanelCloseTests {
    private func makePanel(allowsClose: Bool) -> (MemoPanel, WindowChrome) {
        let panel = MemoPanel(content: Text("Memo"), restoresFrame: false)
        let chrome = WindowChrome()
        chrome.attach(panel)
        panel.onRequestClose = { allowsClose }
        panel.orderFront(nil)
        return (panel, chrome)
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func closeButtonClosesWhenAllowed() async throws {
        let (panel, chrome) = makePanel(allowsClose: true)
        withExtendedLifetime(chrome) { panel.standardWindowButton(.closeButton)?.performClick(nil) }
        await settle { !panel.isVisible }
        #expect(!panel.isVisible)
    }

    @Test func performCloseClosesWhenAllowed() async throws {
        let (panel, chrome) = makePanel(allowsClose: true)
        withExtendedLifetime(chrome) { panel.performClose(nil) }
        await settle { !panel.isVisible }
        #expect(!panel.isVisible)
    }

    @Test func closeStaysOpenWhenRefused() async throws {
        let (panel, chrome) = makePanel(allowsClose: false)
        defer { panel.close() }
        withExtendedLifetime(chrome) {
            panel.standardWindowButton(.closeButton)?.performClick(nil)
            panel.performClose(nil)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.isVisible)
    }
}
