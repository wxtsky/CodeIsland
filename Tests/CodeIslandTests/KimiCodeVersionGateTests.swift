import XCTest
@testable import CodeIsland

/// Kimi Code refuses a whole config that names a hook its release doesn't
/// know, so only the hooks every installed copy takes go in: the version is
/// read from the copies' files, never by running `kimi`.
final class KimiCodeVersionGateTests: XCTestCase {
    private var savedProvider: (() -> String?)?
    private var roots: [String] = []
    private let own: Set<String> = ["StopFailure", "Interrupt", "PermissionRequest", "PermissionResult"]

    override func setUp() {
        super.setUp()
        savedProvider = ConfigInstaller.kimiCodeVersionProvider
    }

    override func tearDown() {
        if let savedProvider { ConfigInstaller.kimiCodeVersionProvider = savedProvider }
        for root in roots { try? FileManager.default.removeItem(atPath: root) }
        roots = []
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeRoot() throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kimi-version-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        roots.append(root)
        return root
    }

    private func kimiCLI(configPath: String) -> CLIConfig {
        CLIConfig(
            name: "Kimi Code CLI", source: "kimi", configPath: configPath, configKey: "hooks",
            format: .kimi, events: ConfigInstaller.defaultEvents(for: .kimi)
        )
    }

    private var shared: Set<String> { Set(ConfigInstaller.defaultEvents(for: .kimi).map { $0.0 }) }

    private func ownEvents(_ version: String?) -> Set<String> {
        let cli = kimiCLI(configPath: "/Users/u/.kimi-code/config.toml")
        return Set(ConfigInstaller.kimiEvents(for: cli, version: version).map { $0.0 }).subtracting(shared)
    }

    private enum Shape {
        /// 0.13.1: `const KIMI_BUILD_INFO = {` at the top level.
        case declared
        /// 2.8.1: assigned inside the bundler's lazy module wrapper.
        case wrapped
    }

    /// The JavaScript a native build carries its version in.
    private func buildInfo(_ version: String, _ shape: Shape) -> String {
        switch shape {
        case .declared:
            return "function optionalBuildString(value) {\n\treturn typeof value === \"string\" && value.length > 0 ? value : void 0;\n}\n"
                + "const KIMI_BUILD_INFO = {\n\tversion: optionalBuildString(\"\(version)\"),\n\tchannel: optionalBuildString(\"\"),\n};\n"
        case .wrapped:
            return "var KIMI_BUILD_INFO;\nvar init_build_info = __esmMin((() => {\n"
                + "\tKIMI_BUILD_INFO = {\n\t\tversion: optionalBuildString(\"\(version)\"),\n\t\tchannel: optionalBuildString(\"\"),\n"
        }
    }

    /// A stand-in for a native build: binary noise around its JavaScript.
    private func writeBuild(_ path: String, version: String?, shape: Shape = .wrapped, before: Int = 3000) throws {
        var bytes = Data((0..<before).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        bytes += Data("if (KIMI_BUILD_INFO.version !== void 0) return KIMI_BUILD_INFO.version;\n".utf8)
        if let version { bytes += Data(buildInfo(version, shape).utf8) }
        bytes += Data((0..<1500).map { UInt8(truncatingIfNeeded: $0 &* 17 &+ 3) })
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try bytes.write(to: URL(fileURLWithPath: path))
    }

    /// `@moonshot-ai/kimi-code` installed in the node_modules folder `folder`.
    @discardableResult
    private func writePackage(in folder: String, version: String?, name: String = "@moonshot-ai/kimi-code") throws -> String {
        let root = folder + "/@moonshot-ai/kimi-code"
        try FileManager.default.createDirectory(atPath: root + "/dist", withIntermediateDirectories: true)
        var manifest: [String: Any] = ["name": name, "bin": ["kimi": "dist/main.mjs"]]
        if let version { manifest["version"] = version }
        try JSONSerialization.data(withJSONObject: manifest).write(to: URL(fileURLWithPath: root + "/package.json"))
        try Data("#!/usr/bin/env node\n".utf8).write(to: URL(fileURLWithPath: root + "/dist/main.mjs"))
        return root
    }

    private func probe(
        home: String, searchPath: String? = nil, prefixes: [String] = [], desktop: Bool = false,
        reading: KimiCodeVersionProbe.Reading = .whenChanged
    ) -> String? {
        KimiCodeVersionProbe.lowestInstalledVersion(
            home: home, searchPath: searchPath, prefixes: prefixes,
            desktopAppInstalled: { desktop }, reading: reading
        )
    }

    // MARK: - Which hooks a release takes

    func testEachReleaseGetsTheHooksItTakes() {
        let approvals: Set<String> = ["StopFailure", "PermissionRequest", "PermissionResult"]
        XCTAssertEqual(ownEvents(nil), ["StopFailure"], "unknown: what every Kimi Code takes")
        XCTAssertEqual(ownEvents("0.1.1"), ["StopFailure"], "the first release on npm")
        XCTAssertEqual(ownEvents("0.7.0"), ["StopFailure"])
        XCTAssertEqual(ownEvents("0.8.0"), approvals)
        XCTAssertEqual(ownEvents("0.13.1"), approvals)
        XCTAssertEqual(ownEvents("0.14.0"), own)
        XCTAssertEqual(ownEvents("2.8.1"), own)
        XCTAssertEqual(ownEvents("2.9.0-canary.20261202093721-262d0ce"), own)
        XCTAssertEqual(ownEvents("0.14.0-canary.1"), approvals, "a pre-release is not counted on for what its release brought")

        let legacy = kimiCLI(configPath: "/Users/u/.kimi/config.toml")
        XCTAssertEqual(Set(ConfigInstaller.kimiEvents(for: legacy, version: "2.8.1").map { $0.0 }), shared, "kimi-cli keeps its table")

        ConfigInstaller.kimiCodeVersionProvider = { "0.13.1" }
        let cli = kimiCLI(configPath: "/Users/u/.kimi-code/config.toml")
        XCTAssertEqual(Set(ConfigInstaller.kimiEvents(for: cli).map { $0.0 }).subtracting(shared), approvals)
    }

    func testVersionsCompareByRelease() {
        XCTAssertTrue(KimiCodeVersionProbe.isLower("0.9.0", than: "0.13.1"), "by number, not by text")
        XCTAssertTrue(KimiCodeVersionProbe.isLower("2.9.0-canary.1", than: "2.9.0"))
        XCTAssertFalse(KimiCodeVersionProbe.isLower("2.9.0", than: "2.9.0-canary.1"))
        XCTAssertTrue(KimiCodeVersionProbe.version("0.14.0", isAtLeast: "0.14.0"))
        XCTAssertFalse(KimiCodeVersionProbe.version("0.13.1", isAtLeast: "0.14.0"))
        for junk in ["", "v2.8.1", "dev", "2.8.1\"", String(repeating: "1", count: 65)] {
            XCTAssertFalse(KimiCodeVersionProbe.isVersion(junk), junk)
        }
    }

    // MARK: - Status and repair

    /// A config installed for a release reads as installed for it, so the
    /// minute's repair pass leaves it be; an update adds what the new release
    /// takes, and an older copy turning up takes out what it would refuse.
    func testStatusFollowsTheVersionWithoutFlapping() throws {
        let fm = FileManager.default
        let dir = try makeRoot() + "/.kimi-code"
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let cli = kimiCLI(configPath: dir + "/config.toml")
        func installed() throws -> Set<String> {
            let contents = try String(contentsOfFile: cli.fullPath, encoding: .utf8)
            return Set(contents.components(separatedBy: "\n").compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("event = ") else { return nil }
                return trimmed.dropFirst("event = ".count).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            })
        }
        func status() -> Bool { ConfigInstaller.isKimiHooksInstalled(at: cli.fullPath, cli: cli, fm: fm) }

        ConfigInstaller.kimiCodeVersionProvider = { "0.13.1" }
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertEqual(try installed().intersection(own), ["StopFailure", "PermissionRequest", "PermissionResult"])
        XCTAssertTrue(status())
        XCTAssertTrue(status(), "asked again, still installed: no rewrite every minute")

        ConfigInstaller.kimiCodeVersionProvider = { "0.14.0" }
        XCTAssertFalse(status(), "Kimi Code updated itself: the repair pass adds Interrupt")
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertEqual(try installed().intersection(own), own)
        XCTAssertTrue(status())

        ConfigInstaller.kimiCodeVersionProvider = { "0.7.0" }
        XCTAssertFalse(status(), "an older copy would refuse the config")
        XCTAssertTrue(ConfigInstaller.installKimiHooks(cli: cli, fm: fm))
        XCTAssertEqual(try installed().intersection(own), ["StopFailure"])
        XCTAssertEqual(try installed().subtracting(own), shared)
        XCTAssertTrue(status())

        ConfigInstaller.kimiCodeVersionProvider = { nil }
        XCTAssertTrue(status(), "unknown expects what every Kimi Code takes")
    }

    // MARK: - Finding the copies

    func testTheOldestCopyDecides() throws {
        let root = try makeRoot()
        let home = root + "/home"
        let prefix = root + "/opt/homebrew"
        try writeBuild(home + "/.kimi-code/bin/kimi", version: "2.8.1")
        XCTAssertEqual(probe(home: home, prefixes: [prefix]), "2.8.1")

        try writePackage(in: prefix + "/lib/node_modules", version: "0.13.1")
        XCTAssertEqual(probe(home: home, prefixes: [prefix]), "0.13.1")

        try writePackage(in: home + "/.nvm/versions/node/v22.19.0/lib/node_modules", version: "0.8.0")
        XCTAssertEqual(probe(home: home, prefixes: [prefix]), "0.8.0")
    }

    func testEveryUsualPackageFolderIsLookedIn() throws {
        let root = try makeRoot()
        let home = root + "/home"
        let prefix = root + "/usr/local"
        for folder in [
            prefix + "/lib/node_modules",
            prefix + "/opt/kimi-code/libexec/lib/node_modules",
            home + "/.npm-global/lib/node_modules",
            home + "/.bun/install/global/node_modules",
            home + "/.config/yarn/global/node_modules",
            home + "/.volta/tools/image/packages/@moonshot-ai/kimi-code/lib/node_modules",
            home + "/Library/pnpm/global/5/node_modules",
            home + "/Library/Application Support/fnm/node-versions/v22.19.0/installation/lib/node_modules",
            home + "/.asdf/installs/nodejs/22.19.0/lib/node_modules",
            home + "/.local/share/mise/installs/node/22.19.0/lib/node_modules",
            home + "/.fnm/node-versions/v22.19.0/installation/lib/node_modules",
            home + "/.nodenv/versions/22.19.0/lib/node_modules",
            home + "/.nodebrew/node/v22.19.0/lib/node_modules",
        ] {
            let package = try writePackage(in: folder, version: "0.4.0")
            XCTAssertEqual(probe(home: home, prefixes: [prefix]), "0.4.0", folder)
            try FileManager.default.removeItem(atPath: package)
        }
        XCTAssertNil(probe(home: home, prefixes: [prefix]))
    }

    /// `npm config set prefix …` moves npm's global installs: `~/.npmrc`
    /// says where, and a package or a `kimi` there counts.
    func testTheNpmrcPrefixIsLookedIn() throws {
        let fm = FileManager.default
        let root = try makeRoot()
        let home = root + "/home"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        let npmrc = URL(fileURLWithPath: home + "/.npmrc")
        for (text, prefix) in [
            ("prefix=~/.npm-packages", home + "/.npm-packages"),
            ("prefix = \"${HOME}/npm/\"", home + "/npm"),
            ("; npm config\n//registry.npmjs.org/:_authToken=x\nprefix=/elsewhere\nprefix=\(root)/custom", root + "/custom"),
        ] {
            try Data((text + "\n").utf8).write(to: npmrc)
            XCTAssertEqual(KimiCodeVersionProbe.npmrcPrefix(home: home), prefix, text)
            let package = try writePackage(in: prefix + "/lib/node_modules", version: "0.4.0")
            XCTAssertEqual(probe(home: home), "0.4.0", text)
            try fm.removeItem(atPath: package)
        }

        // Its bin: a `kimi` there is followed into its package, wherever
        // that is.
        try Data("prefix=~/.npm-packages\n".utf8).write(to: npmrc)
        let package = try writePackage(in: root + "/store/node_modules", version: "0.13.1")
        try fm.createDirectory(atPath: home + "/.npm-packages/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home + "/.npm-packages/bin/kimi", withDestinationPath: package + "/dist/main.mjs")
        XCTAssertEqual(probe(home: home), "0.13.1")

        for text in ["prefix=npm-global", "prefix=${NPM_HOME}/x", "# prefix=/opt/x", "[cache]\nprefix=/opt/x", "prefix=/opt/x\nprefix=relative"] {
            try Data((text + "\n").utf8).write(to: npmrc)
            XCTAssertNil(KimiCodeVersionProbe.npmrcPrefix(home: home), text)
        }
    }

    /// A `kimi` on the PATH is followed into its npm package; one that is
    /// neither a package nor a native build (kimi-cli's Python launcher)
    /// is no Kimi Code.
    func testKimiCommandsAreFollowedOrLeftOut() throws {
        let fm = FileManager.default
        let root = try makeRoot()
        let home = root + "/home"
        let python = root + "/uv/bin"
        try fm.createDirectory(atPath: python, withIntermediateDirectories: true)
        try Data("#!/usr/bin/env python3\nfrom kimi_cli.cli import cli\n".utf8).write(to: URL(fileURLWithPath: python + "/kimi"))
        XCTAssertNil(probe(home: home, searchPath: python), "kimi-cli alone")

        let package = try writePackage(in: root + "/custom/lib/node_modules", version: "0.14.0")
        let bin = root + "/custom/bin"
        try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: bin + "/kimi", withDestinationPath: package + "/dist/main.mjs")
        XCTAssertEqual(probe(home: home, searchPath: "\(python):\(bin)"), "0.14.0")
    }

    /// A copy that is surely Kimi Code but whose version can't be read could
    /// be any release, so the version is unknown, whatever else is found.
    func testACopyThatCannotBeReadMakesTheVersionUnknown() throws {
        let root = try makeRoot()
        let home = root + "/home"
        let prefix = root + "/opt/homebrew"
        try writePackage(in: prefix + "/lib/node_modules", version: "2.8.1")
        XCTAssertEqual(probe(home: home, prefixes: [prefix]), "2.8.1")

        try writeBuild(home + "/.kimi-code/bin/kimi", version: nil)
        XCTAssertNil(probe(home: home, prefixes: [prefix]), "the native build in its own folder, without build info")

        try FileManager.default.removeItem(atPath: home + "/.kimi-code/bin/kimi")
        try writePackage(in: home + "/.bun/install/global/node_modules", version: nil)
        XCTAssertNil(probe(home: home, prefixes: [prefix]), "a package without a version")
    }

    func testKimiCodeDesktopTakesEveryHook() throws {
        let root = try makeRoot()
        let home = root + "/home"
        let prefix = root + "/opt/homebrew"
        XCTAssertNil(probe(home: home, prefixes: [prefix]))
        let desktopOnly = probe(home: home, prefixes: [prefix], desktop: true)
        XCTAssertEqual(ownEvents(desktopOnly), own)

        try writePackage(in: prefix + "/lib/node_modules", version: "0.13.1")
        XCTAssertEqual(probe(home: home, prefixes: [prefix], desktop: true), "0.13.1", "an older CLI beside it decides")
    }

    // MARK: - Reading a native build

    func testTheBuildInfoIsReadFromANativeBuild() throws {
        let root = try makeRoot()
        for (index, shape) in [Shape.declared, .wrapped].enumerated() {
            let path = root + "/kimi-\(index)"
            try writeBuild(path, version: "0.13.1", shape: shape)
            XCTAssertEqual(KimiCodeVersionProbe.versionInBinary(atPath: path), "0.13.1")
            // Read in slices of every alignment, the build info cut anywhere.
            for chunk in stride(from: 150, through: 420, by: 3) {
                XCTAssertEqual(KimiCodeVersionProbe.versionInBinary(atPath: path, chunkSize: chunk), "0.13.1", "slices of \(chunk)")
            }
            try writeBuild(path, version: "0.13.1", shape: shape, before: 0)
            XCTAssertEqual(KimiCodeVersionProbe.versionInBinary(atPath: path, chunkSize: 150), "0.13.1", "at the very start")
        }

        let twice = root + "/twice"
        var bytes = Data(buildInfo("0.13.1", .declared).utf8)
        bytes += Data(buildInfo("2.8.1", .wrapped).utf8)
        try bytes.write(to: URL(fileURLWithPath: twice))
        XCTAssertNil(KimiCodeVersionProbe.versionInBinary(atPath: twice), "two versions: neither is believed")

        let tail = root + "/tail"
        try Data("junk KIMI_BUILD_INFO = {\n\tversion: optionalBuildString(\"2.8".utf8).write(to: URL(fileURLWithPath: tail))
        XCTAssertNil(KimiCodeVersionProbe.versionInBinary(atPath: tail), "cut off at the end")
        XCTAssertNil(KimiCodeVersionProbe.versionInBinary(atPath: root + "/missing"))
    }

    /// The version is read again once the file's size or modification time
    /// changes (Kimi's updater replaces it in place), and not before.
    func testAChangedBuildIsReadAgain() throws {
        let fm = FileManager.default
        let path = try makeRoot() + "/kimi"
        let read: (String) -> String? = { KimiCodeVersionProbe.versionInBinary(atPath: $0) }
        let when = Date(timeIntervalSince1970: 1_780_000_000)
        try writeBuild(path, version: "0.13.1")
        try fm.setAttributes([.modificationDate: when], ofItemAtPath: path)
        XCTAssertEqual(KimiCodeVersionProbe.cachedVersion(of: path, read: read), "0.13.1")

        try writeBuild(path, version: "0.14.0")
        try fm.setAttributes([.modificationDate: when], ofItemAtPath: path)
        XCTAssertEqual(KimiCodeVersionProbe.cachedVersion(of: path, read: read), "0.13.1", "same size and time: the reading stands")

        try fm.setAttributes([.modificationDate: when.addingTimeInterval(60)], ofItemAtPath: path)
        XCTAssertEqual(KimiCodeVersionProbe.cachedVersion(of: path, read: read), "0.14.0")
    }

    /// On the main thread a native build is not read: a reading counts only
    /// while the build is the file it was read from. A Reinstall clicked
    /// after an older Kimi Code went in over a newer one would otherwise
    /// write a hook the older one refuses.
    func testTheMainThreadCountsABuildOnlyAsItWasRead() throws {
        let fm = FileManager.default
        let root = try makeRoot()
        let home = root + "/home"
        let build = home + "/.kimi-code/bin/kimi"
        let when = Date(timeIntervalSince1970: 1_780_000_000)
        try writeBuild(build, version: "0.14.0")
        try fm.setAttributes([.modificationDate: when], ofItemAtPath: build)
        XCTAssertNil(probe(home: home, reading: .cachedOnly), "never read: unknown")
        XCTAssertEqual(probe(home: home, reading: .whenChanged), "0.14.0")
        XCTAssertEqual(probe(home: home, reading: .cachedOnly), "0.14.0", "the build it read")

        // 0.13.1 installed over it: the same size, a later time.
        try writeBuild(build, version: "0.13.1")
        try fm.setAttributes([.modificationDate: when.addingTimeInterval(60)], ofItemAtPath: build)
        let unread = KimiCodeVersionProbe.fileReading(of: build, readAfresh: false) { _ in
            XCTFail("a build read on the main thread")
            return nil
        }
        XCTAssertEqual(unread, .unknown)
        XCTAssertNil(probe(home: home, reading: .cachedOnly), "changed since: unknown, not the 0.14.0 it was")
        XCTAssertEqual(ownEvents(probe(home: home, reading: .cachedOnly)), ["StopFailure"], "what every Kimi Code takes")

        XCTAssertEqual(probe(home: home, reading: .whenChanged), "0.13.1")
        XCTAssertEqual(probe(home: home, reading: .cachedOnly), "0.13.1")
    }

    /// A native build elsewhere (KIMI_INSTALL_DIR set to a folder on the
    /// PATH) changed since it was read is not taken for kimi-cli's launcher
    /// on the main thread, which would leave the newer copies to decide.
    func testAKimiChangedElsewhereIsUnknownOnTheMainThread() throws {
        let fm = FileManager.default
        let root = try makeRoot()
        let home = root + "/home"
        let bin = root + "/tools/bin"
        let prefix = root + "/opt/homebrew"
        let when = Date(timeIntervalSince1970: 1_780_000_000)
        try writePackage(in: prefix + "/lib/node_modules", version: "2.8.1")
        try writeBuild(bin + "/kimi", version: "0.14.0")
        try fm.setAttributes([.modificationDate: when], ofItemAtPath: bin + "/kimi")
        XCTAssertEqual(probe(home: home, searchPath: bin, prefixes: [prefix]), "0.14.0")
        XCTAssertEqual(probe(home: home, searchPath: bin, prefixes: [prefix], reading: .cachedOnly), "0.14.0")

        try writeBuild(bin + "/kimi", version: "0.13.1")
        try fm.setAttributes([.modificationDate: when.addingTimeInterval(60)], ofItemAtPath: bin + "/kimi")
        XCTAssertNil(probe(home: home, searchPath: bin, prefixes: [prefix], reading: .cachedOnly))
        XCTAssertEqual(probe(home: home, searchPath: bin, prefixes: [prefix]), "0.13.1")
    }
}
