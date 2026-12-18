import SQLite3
import XCTest
@testable import CodeIsland
@testable import CodeIslandCore

/// A MiniMax Code turn that is stopped or fails sends no Stop hook, and the
/// desktop app's process outlives every turn. The cleanup tick asks MiniMax's
/// own turn store about quiet cards (`MinimaxTurnStore`).
@MainActor
final class MinimaxTurnEndTests: XCTestCase {
    func testAnEndedTurnSettlesItsQuietCard() async throws {
        let appState = appState(ended: ["parent"])
        appState.sessions["parent"] = card()
        appState.sessions["parent"]?.currentTool = "bash"
        appState.settleEndedMinimaxTurns()
        XCTAssertEqual(appState.sessions["parent"]?.status, .running, "the tick did not wait for the read")
        await waitUntil("the card kept running") { appState.sessions["parent"]?.status == .idle }
        XCTAssertNil(appState.sessions["parent"]?.currentTool)
    }

    func testAnEndedTaskClosesAndItsRunningParentStaysActive() async throws {
        let appState = appState(ended: ["task"])
        var parent = card()
        parent.subagents["task"] = SubagentState(agentId: "task", agentType: "explore")
        appState.sessions["parent"] = parent
        appState.settleEndedMinimaxTurns()
        await waitUntil("the task stayed on the card") { appState.sessions["parent"]?.subagents.isEmpty == true }
        XCTAssertEqual(appState.sessions["parent"]?.hasClosedSubagentId("task"), true)
        XCTAssertEqual(appState.sessions["parent"]?.status, .running)
    }

    func testOnlyQuietRunningLocalMinimaxCardsSettle() async throws {
        let ids: Set<String> = ["quiet", "active", "waiting", "other"]
        let appState = appState(ended: ids)
        appState.sessions["quiet"] = card()
        appState.sessions["active"] = card(quietFor: 0)
        appState.sessions["waiting"] = card(status: .waitingApproval)
        appState.sessions["other"] = card(source: "claude")
        appState.settleEndedMinimaxTurns()
        await waitUntil("the quiet card kept running") { appState.sessions["quiet"]?.status == .idle }
        XCTAssertEqual(appState.sessions["active"]?.status, .running)
        XCTAssertEqual(appState.sessions["waiting"]?.status, .waitingApproval)
        XCTAssertEqual(appState.sessions["other"]?.status, .running)
    }

    func testTheStoresLatestTurnDecides() throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("minimax-turns-\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE local_runtime_turn_ingress (session_id TEXT, status TEXT, accepted_at_ms INTEGER);
            INSERT INTO local_runtime_turn_ingress VALUES
              ('again', 'completed', 1), ('again', 'accepted', 2),
              ('stopped', 'accepted', 1), ('stopped', 'aborted', 2);
            """, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        XCTAssertEqual(MinimaxTurnStore.endedSessions(among: ["again", "stopped", "unknown"], databasePath: path), ["stopped"])
        XCTAssertEqual(MinimaxTurnStore.endedSessions(among: ["stopped"], databasePath: path + "-missing"), [])
    }

    private func appState(ended: Set<String>) -> AppState {
        let appState = AppState()
        appState.storeReaders = .inert
        appState.storeReaders.minimaxEndedSessions = { $0.intersection(ended) }
        return appState
    }

    private func card(source: String = "minimax", status: AgentStatus = .running, quietFor: TimeInterval = 60) -> SessionSnapshot {
        var card = SessionSnapshot()
        card.source = source
        card.status = status
        card.lastActivity = Date().addingTimeInterval(-quietFor)
        return card
    }

    private func waitUntil(_ failure: String, _ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail(failure)
    }
}
