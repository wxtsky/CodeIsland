import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// Codex's desktop app has been the ChatGPT app since 2026-07-09, still
/// com.openai.codex; the ChatGPT app before it is ChatGPT Classic,
/// com.openai.chat, which runs no Codex
/// (help.openai.com/en/articles/20001276).
final class ChatGPTAppTests: XCTestCase {
    func testCodexsDesktopAppGoesByChatGPT() {
        var desktop = SessionSnapshot()
        desktop.source = "codex"
        desktop.termBundleId = "com.openai.codex"
        XCTAssertEqual(desktop.terminalName, "ChatGPT")
        XCTAssertEqual(desktop.mascotSource, "codex")
        XCTAssertEqual(SessionSnapshot.sourceForAppBundleId("com.openai.codex"), "codex")
        XCTAssertEqual(TerminalActivator.nativeAppBundles["com.openai.codex"], "ChatGPT")
    }

    func testChatGPTClassicIsNotCodex() {
        XCTAssertNil(SessionSnapshot.sourceForAppBundleId("com.openai.chat"))
        XCTAssertNil(TerminalActivator.nativeAppBundles["com.openai.chat"])
        var classic = SessionSnapshot()
        classic.source = "codex"
        classic.termBundleId = "com.openai.chat"
        XCTAssertNotEqual(classic.terminalName, "ChatGPT")
    }
}
