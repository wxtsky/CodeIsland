import XCTest
@testable import CodeIsland
import CodeIslandCore

/// Grok switched off in CodeIsland: its own hook comes out, and the Claude
/// Code and Cursor hooks Grok imports, which then reach the island as Grok's
/// events, are dropped too. While Grok is on, they show whenever Grok's own
/// hook isn't installed.
final class GrokSwitchedOffTests: XCTestCase {
    private var savedArguments: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        savedArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    }

    override func tearDown() {
        UserDefaults.standard.setVolatileDomain(savedArguments, forName: UserDefaults.argumentDomain)
        super.tearDown()
    }

    /// The argument domain outranks what other test runs write to the
    /// shared defaults.
    private func switchGrok(_ enabled: Bool) {
        var domain = savedArguments
        domain["cli_enabled_grok"] = enabled
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    private func event(imported: Bool) throws -> HookEvent {
        var json: [String: Any] = [
            "hook_event_name": "Stop", "hookEventName": "Stop",
            "session_id": "019ad6a4-0000-7000-8000-000000000001", "_source": "grok",
        ]
        if imported { json[GrokHookForwardingPolicy.importedHookKey] = true }
        return try XCTUnwrap(HookEvent(json: json))
    }

    func testImportedCopiesAreDroppedWhileTheUserHasGrokOff() throws {
        switchGrok(false)
        XCTAssertTrue(HookServer.dropsImportedGrokHook(try event(imported: true), grokEnabled: ConfigInstaller.isEnabled(source: "grok")))
        switchGrok(true)
        XCTAssertFalse(HookServer.dropsImportedGrokHook(try event(imported: true), grokEnabled: ConfigInstaller.isEnabled(source: "grok")))
    }

    /// Only the imported copies: an event of CodeIsland's own Grok hook, or
    /// of a remote host, carries no mark.
    func testOtherGrokEventsAreLeftAlone() throws {
        XCTAssertFalse(HookServer.dropsImportedGrokHook(try event(imported: false), grokEnabled: false))
        XCTAssertFalse(HookServer.dropsImportedGrokHook(try event(imported: false), grokEnabled: true))
    }
}
