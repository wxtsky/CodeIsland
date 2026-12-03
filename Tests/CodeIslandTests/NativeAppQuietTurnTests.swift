import XCTest
import Darwin
@testable import CodeIsland
import CodeIslandCore

/// How long a native app's card may think with no tool and no hook before
/// it settles idle. The apps mapped up to 1.0.42 keep their 30 s; an app
/// mapped since settles like a CLI, its transcript read meanwhile.
final class NativeAppQuietTurnTests: XCTestCase {
    private func card(_ source: String, in bundleId: String) -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = source
        session.termBundleId = bundleId
        return session
    }

    private func steps(_ session: SessionSnapshot, at seconds: [TimeInterval]) -> [AppState.QuietTurnStep] {
        seconds.map { AppState.quietTurnStep(for: session, elapsed: $0) }
    }

    /// Kimi Code Desktop and the other apps mapped since: still thinking at
    /// 60 s, idle after 300 s, their transcript asked from 3 s on.
    func testAnAppMappedSinceThinksAsLongAsACLI() {
        for (bundleId, source) in [
            ("com.kimi.code.desktop", "kimi"),
            ("com.kimi.code.desktop.canary", "kimi"),
            ("com.alibaba.qwen-code", "qwen"),
            ("dev.zcode.app", "zcode"),
            ("dev.zcode.app.preview", "zcode"),
            ("ai.openclaw.mac", "openclaw"),
            ("ai.opencode.desktop.beta", "opencode"),
        ] {
            let session = card(source, in: bundleId)
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertEqual(
                steps(session, at: [1, 10, 31, 60, 299, 301]),
                [.wait, .readTurnEnd, .readTurnEnd, .readTurnEnd, .readTurnEnd, .settle],
                bundleId
            )
        }
    }

    /// Claude Desktop, Codex, Qoder and the rest mapped up to 1.0.42: their
    /// transcript asked from 3 s, idle after 30 s, as before.
    func testTheAppsMappedBeforeStillSettleAfterThirtySeconds() {
        let mapped: [(String, String)] = [
            ("com.google.GeminiMacOS", "gemini"),
            ("com.todesktop.230313mzl4w4u92", "cursor"),
            ("com.trae.app", "trae"),
            ("cn.trae.app", "traecn"),
            ("com.qoder.ide", "qoder"),
            ("com.qoder.app", "qoder"),
            ("com.qodercn.app", "qoder-cli"),
            ("com.factory.app", "droid"),
            ("com.tencent.codebuddy", "codebuddy"),
            ("com.tencent.codebuddy.cn", "codybuddycn"),
            ("com.stepfun.app", "stepfun"),
            ("com.openai.codex", "codex"),
            ("ai.opencode.desktop", "opencode"),
            ("com.google.antigravity", "google-antigravity"),
            ("com.anthropic.claudefordesktop", "claude"),
            ("com.alipay.dtcoder.ide", "aiwork"),
            ("com.xiaomi.mimo.desktop", "mimo"),
            ("com.xiaomi.mimo.desktop-ai", "mimo"),
            ("com.deepseek.dsh", "dsh"),
        ]
        XCTAssertEqual(Set(mapped.map(\.0)), AppState.quickSettlingAppBundleIds)
        for (bundleId, source) in mapped {
            let session = card(source, in: bundleId)
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertEqual(steps(session, at: [1, 10, 29, 31]), [.wait, .readTurnEnd, .readTurnEnd, .settle], bundleId)
        }
    }

    /// Neither are the ids the other branch maps (Factory's app and its
    /// earlier Electron build, Antigravity's editor): their cards, mapped or
    /// not, think for 300 s like a CLI's.
    func testTheOtherBranchsNewAppsWaitFiveMinutes() {
        for (bundleId, source) in [
            ("ai.factory.desktop", "droid"),
            ("com.electron.factory", "droid"),
            ("com.google.antigravity-ide", "google-antigravity"),
        ] {
            XCTAssertFalse(AppState.quickSettlingAppBundleIds.contains(bundleId), bundleId)
            XCTAssertEqual(
                [31, 60, 299, 301].map { AppState.quietTurnStep(nativeAppBundleId: bundleId, elapsed: $0) },
                [.readTurnEnd, .readTurnEnd, .readTurnEnd, .settle],
                bundleId
            )
            let at = steps(card(source, in: bundleId), at: [31, 60, 299, 301])
            XCTAssertFalse(at.dropLast().contains(.settle), "\(bundleId): still thinking before 300 s")
            XCTAssertEqual(at.last, .settle, bundleId)
        }
    }

    func testACLICardWaitsOutItsTimeout() {
        let session = card("kimi", in: "com.apple.Terminal")
        XCTAssertFalse(session.isNativeAppMode)
        XCTAssertEqual(steps(session, at: [1, 10, 60, 299, 301]), [.wait, .wait, .wait, .wait, .settle])
        let inTheAppsTerminal = card("claude", in: "com.qoder.ide")
        XCTAssertFalse(inTheAppsTerminal.isNativeAppMode, "a CLI in an app's terminal is a CLI")
        XCTAssertEqual(steps(inTheAppsTerminal, at: [31, 301]), [.wait, .settle])
    }

    /// The transcript read still settles a native card well before its
    /// timeout once it shows the turn ended.
    @MainActor
    func testATranscriptThatShowsTheTurnEndedSettlesTheCard() async throws {
        for (sessionId, source, bundleId, quiet) in [
            ("k", "kimi", "com.kimi.code.desktop", 60.0),
            ("q", "qoder", "com.qoder.ide", 10.0),
        ] {
            let appState = AppState()
            appState.storeReaders = .inert
            let lastActivity = Date().addingTimeInterval(-quiet)
            appState.storeReaders.nativeAppFinishedTurn = { _, _ in lastActivity.addingTimeInterval(1) }
            let payload: [String: Any] = [
                "hook_event_name": "UserPromptSubmit", "session_id": sessionId, "_source": source,
                "cwd": "/tmp/quiet-turn", "prompt": "hi", "_ppid": Int(getpid()), "_term_bundle": bundleId,
            ]
            appState.handleEvent(try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload))))
            appState.sessions[sessionId]?.status = .processing
            appState.sessions[sessionId]?.currentTool = nil
            appState.sessions[sessionId]?.toolDescription = nil
            appState.sessions[sessionId]?.lastActivity = lastActivity
            let session = try XCTUnwrap(appState.sessions[sessionId])
            XCTAssertTrue(session.isNativeAppMode, bundleId)
            XCTAssertEqual(AppState.quietTurnStep(for: session, elapsed: quiet), .readTurnEnd, bundleId)

            appState.checkNativeAppTurnEnded(sessionId: sessionId, session: session, settleTime: AppState.nativeTurnReadDelay)
            await waitUntil("\(bundleId): the turn's end never settled the card") { appState.sessions[sessionId]?.status == .idle }
        }
    }
}
