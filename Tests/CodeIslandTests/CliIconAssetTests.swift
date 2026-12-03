import AppKit
import XCTest
@testable import CodeIsland

/// The bundled agent logos in Resources/cli-icons: each agent's own art,
/// with transparency, large enough to stay crisp on a Retina card.
final class CliIconAssetTests: XCTestCase {
    private func assetData(_ name: String) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.appModule.url(forResource: name, withExtension: "png", subdirectory: "Resources/cli-icons"),
            "\(name).png is bundled"
        )
        return try Data(contentsOf: url)
    }

    private func assertCrispTransparentAsset(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try assetData(name)), file: file, line: line)
        XCTAssertGreaterThanOrEqual(rep.pixelsWide, 256, "\(name).png width", file: file, line: line)
        XCTAssertEqual(rep.pixelsWide, rep.pixelsHigh, "\(name).png is square", file: file, line: line)
        XCTAssertTrue(rep.hasAlpha, "\(name).png has transparency", file: file, line: line)
    }

    /// pi's icon was a copy of OpenCode's; it is now pi's own logo
    /// (pi.dev/logo-auto.svg), which Oh My Pi keeps sharing.
    func testPiHasItsOwnLogo() throws {
        try assertCrispTransparentAsset("pi")
        XCTAssertNotEqual(try assetData("pi"), try assetData("opencode"))
        XCTAssertEqual(cliIconFiles["pi"], "pi")
        XCTAssertEqual(cliIconFiles["omp"], "pi")
    }

    /// Hermes's was a blurry 48 px copy of the Nous girl; it is now the
    /// desktop app's own icon at full resolution.
    func testHermesLogoIsHighResolution() throws {
        try assertCrispTransparentAsset("hermes")
        XCTAssertEqual(cliIconFiles["hermes"], "hermes")
    }

    /// The Kimi Code mark (its face over a terminal prompt) instead of the
    /// Kimi app's "K".
    func testKimiShowsTheKimiCodeLogo() throws {
        try assertCrispTransparentAsset("kimi")
        XCTAssertEqual(cliIconFiles["kimi"], "kimi")
    }

    /// Qwen Code's mark is now plain blue (#082DFF); the purple gradient
    /// star it replaced was 84 px.
    func testQwenLogoIsHighResolution() throws {
        try assertCrispTransparentAsset("qwen")
        XCTAssertEqual(cliIconFiles["qwen"], "qwen")
    }
}
