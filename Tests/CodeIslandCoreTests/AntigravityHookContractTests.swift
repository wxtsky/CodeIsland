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
}
