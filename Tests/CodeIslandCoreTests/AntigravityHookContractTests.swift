import XCTest
@testable import CodeIslandCore

/// #339 — Antigravity's PreToolUse gate fails closed and `allow` delegates to
/// Antigravity's default permission policy without bypassing native prompts.
final class AntigravityHookContractTests: XCTestCase {
    func testAntigravityPreToolUseDefersToNativePermissionWithADocumentedDecision() throws {
        let stdout = try XCTUnwrap(
            AntigravityHookContract.hookStdout(source: "google-antigravity", eventName: "PreToolUse")
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any]
        )
        // Exactly one field, camelCase, from the documented vocabulary
        // (allow | auto_approve | deny | ask | force_ask | deny_unless_prior_grant).
        XCTAssertEqual(object.count, 1)
        XCTAssertEqual(object["decision"] as? String, "allow")
    }

    func testAliasesOfAgyGetTheSameAnswer() {
        for source in ["agy", "antigravity-cli", "Google-Antigravity"] {
            XCTAssertEqual(
                AntigravityHookContract.hookStdout(source: source, eventName: "PreToolUse"),
                #"{"decision":"allow"}"#,
                source
            )
        }
    }

    /// Gemini CLI has no PreToolUse — only agy reading `--source gemini` hooks
    /// sends one — so it gets the Antigravity answer. Gemini CLI's own
    /// BeforeTool approval keeps its blocking island card.
    func testGeminiTaggedPreToolUseIsAgyButBeforeToolIsNot() {
        XCTAssertTrue(AntigravityHookContract.isAntigravityPreToolUse(source: "gemini", eventName: "PreToolUse"))
        XCTAssertFalse(AntigravityHookContract.isAntigravityPreToolUse(source: "gemini", eventName: "BeforeTool"))
    }

    func testOtherEventsAndAgentsOweNoDecision() {
        for event in ["PostToolUse", "Stop", "PreInvocation", "PostInvocation"] {
            XCTAssertNil(AntigravityHookContract.hookStdout(source: "google-antigravity", eventName: event), event)
        }
        // "antigravity" names Google Antigravity now; it was a separate source
        // whose hooks no Antigravity ran.
        XCTAssertEqual(
            AntigravityHookContract.hookStdout(source: "antigravity", eventName: "PreToolUse"),
            AntigravityHookContract.deferToNativePermission
        )
        XCTAssertNil(AntigravityHookContract.hookStdout(source: "claude", eventName: "PreToolUse"))
        XCTAssertNil(AntigravityHookContract.hookStdout(source: nil, eventName: "PreToolUse"))
        XCTAssertNil(AntigravityHookContract.hookStdout(source: "google-antigravity", eventName: nil))
    }

    func testStopBackgroundDetectionRespectsFullyIdleAndTerminationReasons() throws {
        func makeStop(_ payload: [String: Any]) throws -> HookEvent {
            var full = payload
            full["hook_event_name"] = "Stop"
            full["session_id"] = "agy-stop"
            let data = try JSONSerialization.data(withJSONObject: full)
            return try XCTUnwrap(HookEvent(from: data))
        }

        XCTAssertTrue(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ])))
        XCTAssertTrue(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
        ])))
        XCTAssertTrue(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fully_idle": false,
        ])))
        XCTAssertTrue(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "is_truncation_recovery": true,
        ])))

        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": true,
            "terminationReason": "NO_TOOL_CALL",
            "error": "",
        ])))
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
            "terminationReason": "USER_CANCELED",
            "error": "",
        ])))
        XCTAssertTrue(AntigravityHookContract.stopWasInterrupted(try makeStop([
            "fullyIdle": false,
            "terminationReason": "USER_CANCELED",
        ])))
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
            "terminationReason": "ERROR",
            "error": "",
        ])))
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
            "terminationReason": "NO_TOOL_CALL",
            "error": "boom",
        ])))
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "fullyIdle": false,
            "terminationReason": "MAX_INVOCATIONS",
        ])))
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "is_truncation_recovery": true,
            "terminationReason": "USER_CANCELED",
        ])), "cancellation must take precedence over truncation recovery")
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "is_truncation_recovery": true,
            "error": "boom",
        ])), "errors must take precedence over truncation recovery")
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "is_truncation_recovery": true,
            "fullyIdle": true,
        ])), "fullyIdle=true must take precedence over truncation recovery")
        XCTAssertFalse(AntigravityHookContract.stopWaitsOnBackgroundWork(try makeStop([
            "_source": "claude",
            "fullyIdle": false,
        ])), "non-Antigravity sources must not use Antigravity background stop detection")
    }
}
