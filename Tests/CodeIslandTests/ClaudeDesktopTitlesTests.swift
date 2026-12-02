import XCTest
import Darwin
import CodeIslandCore
@testable import CodeIsland

final class ClaudeDesktopTitlesTests: XCTestCase {
    private var root: URL!
    private var orgDirectory: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-desktop-titles-\(UUID().uuidString)", isDirectory: true)
        orgDirectory = root.appendingPathComponent("account/org", isDirectory: true)
        try FileManager.default.createDirectory(at: orgDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The app's file for the Code-tab session `hostId`.
    @discardableResult
    private func writeSession(_ hostId: String, _ json: [String: Any], in directory: URL? = nil) throws -> URL {
        let url = (directory ?? orgDirectory).appendingPathComponent(hostId + ".json")
        let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        try data.write(to: url)
        return url
    }

    func testFindsTheTitleByTheHostSessionId() throws {
        try writeSession("local_a", ["cliSessionId": "cli-1", "sessionId": "local_a", "title": "Fix the login flow"])
        try writeSession("local_b", ["cliSessionId": "cli-2", "sessionId": "local_b", "title": "  Other  "])
        let titles = ClaudeDesktopTitles(root: root)

        XCTAssertEqual(titles.title(hostSessionId: "local_a", cliSessionId: "cli-1"), "Fix the login flow")
        XCTAssertEqual(titles.title(hostSessionId: "local_b", cliSessionId: "cli-2"), "Other")
        XCTAssertNil(titles.title(hostSessionId: "local_c", cliSessionId: "cli-3"))
    }

    /// A process that inherited a Code-tab session's id (a `claude -p` it
    /// ran) is not that session, and doesn't take its title.
    func testTheFileMustNameTheCardsOwnCliSession() throws {
        try writeSession("local_a", ["cliSessionId": "cli-1", "title": "Fix the login flow"])

        XCTAssertNil(ClaudeDesktopTitles(root: root).title(hostSessionId: "local_a", cliSessionId: "cli-child"))
    }

    func testOnlyAWellFormedHostIdIsLookedUp() throws {
        try writeSession("deleted_c", ["cliSessionId": "cli-3", "title": "Gone"])
        let titles = ClaudeDesktopTitles(root: root)

        XCTAssertNil(titles.title(hostSessionId: "deleted_c", cliSessionId: "cli-3"))
        XCTAssertNil(titles.title(hostSessionId: "local_../../x", cliSessionId: "cli-3"))
    }

    func testTheFileIsFoundUnderEveryAccountAndOrg() throws {
        let other = root.appendingPathComponent("account-2/org-2", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try writeSession("local_d", ["cliSessionId": "cli-4", "title": "Elsewhere"], in: other)

        XCTAssertEqual(ClaudeDesktopTitles(root: root).title(hostSessionId: "local_d", cliSessionId: "cli-4"), "Elsewhere")
    }

    func testABlankTitleIsNoTitle() throws {
        try writeSession("local_d", ["cliSessionId": "cli-4", "title": "   "])

        XCTAssertNil(ClaudeDesktopTitles(root: root).title(hostSessionId: "local_d", cliSessionId: "cli-4"))
    }

    func testARenameIsPickedUp() throws {
        let url = try writeSession("local_f", ["cliSessionId": "cli-6", "title": "Old"])
        let titles = ClaudeDesktopTitles(root: root)
        XCTAssertEqual(titles.title(hostSessionId: "local_f", cliSessionId: "cli-6"), "Old")

        try writeSession("local_f", ["cliSessionId": "cli-6", "title": "New"])
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: url.path)

        XCTAssertEqual(titles.title(hostSessionId: "local_f", cliSessionId: "cli-6"), "New")
    }

    func testAMissingRootFindsNothing() {
        let titles = ClaudeDesktopTitles(root: root.appendingPathComponent("missing"))
        XCTAssertNil(titles.title(hostSessionId: "local_a", cliSessionId: "cli-1"))
    }

    /// Only the app's own files are read: a symlink at the path is not followed.
    func testASymlinkIsNotFollowed() throws {
        let target = root.appendingPathComponent("elsewhere.json")
        try JSONSerialization.data(withJSONObject: ["cliSessionId": "cli-5", "title": "Linked"]).write(to: target)
        try FileManager.default.createSymbolicLink(
            at: orgDirectory.appendingPathComponent("local_e.json"), withDestinationURL: target)

        XCTAssertNil(ClaudeDesktopTitles(root: root).title(hostSessionId: "local_e", cliSessionId: "cli-5"))
    }

    /// A FIFO at the path is passed over at once: opened for reading the
    /// usual way, it waits for a writer, with every title lookup behind it.
    func testAFIFOIsPassedOverWithoutWaiting() throws {
        let path = orgDirectory.appendingPathComponent("local_g.json").path
        XCTAssertEqual(mkfifo(path, 0o600), 0)
        let titles = ClaudeDesktopTitles(root: root)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = titles.title(hostSessionId: "local_g", cliSessionId: "cli-7")
            done.signal()
        }
        if done.wait(timeout: .now() + asyncTestTimeout) == .timedOut {
            // Let the blocked open go before failing.
            let writer = open(path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
            XCTFail("the lookup waited on a FIFO")
        }
    }

    /// The app's files are a few KB; a far larger one is not read.
    func testAnOversizedFileIsNotRead() throws {
        let filler = String(repeating: "x", count: ClaudeDesktopTitles.maxFileBytes)
        try writeSession("local_h", ["cliSessionId": "cli-8", "title": "Huge", "zzz": filler])

        XCTAssertNil(ClaudeDesktopTitles(root: root).title(hostSessionId: "local_h", cliSessionId: "cli-8"))
    }

    // MARK: - SessionTitleStore

    private func writeTranscript(_ lines: [String]) throws -> String {
        let url = root.appendingPathComponent("moved-project/session.jsonl")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func testTheDesktopTitleWinsOverTheTranscript() throws {
        try writeSession("local_i", ["cliSessionId": "cli-9", "title": "Desktop title"])
        let transcript = try writeTranscript([#"{"type":"custom-title","customTitle":"Transcript title"}"#])

        let resolved = SessionTitleStore.title(
            for: "cli-9", provider: "claude", cwd: nil, transcriptPath: transcript,
            claudeDesktopSessionId: "local_i", desktopTitles: ClaudeDesktopTitles(root: root))

        XCTAssertEqual(resolved, ResolvedSessionTitle(title: "Desktop title", source: .claudeDesktopTitle))
    }

    /// A session the Claude app didn't run carries no host id: nothing in the
    /// app's folder is read for it, and its transcript names it.
    func testASessionWithoutAHostIdReadsItsTranscript() throws {
        try writeSession("local_j", ["cliSessionId": "cli-10", "title": "Desktop title"])
        let transcript = try writeTranscript([#"{"type":"ai-title","aiTitle":"Generated title"}"#])

        let resolved = SessionTitleStore.title(
            for: "cli-10", provider: "claude", cwd: nil, transcriptPath: transcript,
            desktopTitles: ClaudeDesktopTitles(root: root))

        XCTAssertEqual(resolved, ResolvedSessionTitle(title: "Generated title", source: .claudeAiTitle))
    }

    func testWithoutADesktopTitleTheHooksTranscriptPathIsRead() throws {
        // The cwd no longer matches the project dir the transcript sits under.
        let transcript = try writeTranscript([
            #"{"type":"ai-title","aiTitle":"Generated title"}"#,
            #"{"type":"custom-title","customTitle":"Renamed title"}"#,
        ])

        let resolved = SessionTitleStore.title(
            for: "cli-11", provider: "claude", cwd: root.appendingPathComponent("elsewhere").path,
            transcriptPath: transcript, claudeDesktopSessionId: "local_missing",
            desktopTitles: ClaudeDesktopTitles(root: root))

        XCTAssertEqual(resolved, ResolvedSessionTitle(title: "Renamed title", source: .claudeCustomTitle))
    }

    func testAMissingTranscriptPathFindsNothingWithoutACwd() {
        let resolved = SessionTitleStore.claudeTitle(
            sessionId: "cli-12", cwd: nil, transcriptPath: root.appendingPathComponent("none.jsonl").path)
        XCTAssertNil(resolved)
    }

    // MARK: - AppState

    /// A Code-tab session's hooks carry the app's id for it, and its title
    /// lookup takes the id along; a terminal session's carries none.
    @MainActor
    func testTheLookupCarriesTheCodeTabSessionsHostId() async throws {
        let appState = AppState()
        appState.storeReaders = .inert
        let lookups = LookupRecorder()
        appState.storeReaders.title = { lookups.record($0); return nil }

        for (sessionId, host) in [("cli-desktop", "local_0123" as String?), ("cli-terminal", nil)] {
            var payload: [String: Any] = [
                "hook_event_name": "UserPromptSubmit", "session_id": sessionId, "_source": "claude",
                "cwd": "/tmp/desktop-titles", "prompt": "hi",
            ]
            if let host { payload["_claude_desktop_session"] = host }
            appState.handleEvent(try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload))))
        }

        await waitUntil("both lookups ran") { lookups.all.count >= 2 }
        let byId = Dictionary(lookups.all.map { ($0.sessionId, $0) }, uniquingKeysWith: { _, new in new })
        XCTAssertEqual(byId["cli-desktop"]?.claudeDesktopSessionId, "local_0123")
        XCTAssertNotNil(byId["cli-terminal"])
        XCTAssertNil(byId["cli-terminal"]?.claudeDesktopSessionId)
    }
}

private final class LookupRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var lookups: [ProviderTitleLookup] = []

    func record(_ lookup: ProviderTitleLookup) { lock.withLock { lookups.append(lookup) } }
    var all: [ProviderTitleLookup] { lock.withLock { lookups } }
}
