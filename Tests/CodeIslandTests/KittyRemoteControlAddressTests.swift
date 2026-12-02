import XCTest
@testable import CodeIsland
import CodeIslandCore

/// The kitty jump used to depend on the hook carrying `KITTY_LISTEN_ON`: an
/// agent whose extension was loaded before that key existed, or a card
/// restored from an older build, had no address, and a click could only raise
/// kitty. The CLI process's own environment still names the kitty instance it
/// runs in, so the jump reads it directly — no hook, no extension reload, and
/// no particular order for the app, kitty and the CLI to start in.
///
/// Whatever names it, the address is only used when it is a UNIX socket this
/// user owns, as kitty's `listen_on` makes one: `kitten @ --to` would also
/// dial a `tcp:` host or write to an `fd:`, and the hook's value is whatever
/// its payload says.
final class KittyRemoteControlAddressTests: XCTestCase {
    private var child: Process?
    private var paths: [String] = []

    override func tearDown() {
        child?.terminate()
        child?.waitUntilExit()
        child = nil
        for path in paths { unlink(path) }
        paths = []
        super.tearDown()
    }

    /// A socket file this user owns, like the one kitty's `listen_on` creates;
    /// its `--to` address. Short enough for `sun_path`.
    private func makeSocket() throws -> String {
        let path = NSTemporaryDirectory() + "kitty-\(UUID().uuidString.prefix(8))"
        try leaveSocket(at: path)
        paths.append(path)
        return "unix:" + path
    }

    /// The package's own stub rather than a system binary: the kernel withholds
    /// a platform binary's environment (`KERN_PROCARGS2` answers with argv
    /// only), while a third-party agent CLI's is readable — the stub stands in
    /// for one, as it does for the bridge's ancestry tests.
    private func stubURL() throws -> URL {
        let url = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("codeisland-golden-stub")
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw XCTSkip("codeisland-golden-stub is not built next to the tests (swift build --build-tests)")
        }
        return url
    }

    /// A stand-in agent CLI; `listenOn` nil runs it in a kitty without a socket.
    private func spawnStub(listenOn address: String?) throws -> Process {
        let process = Process()
        process.executableURL = try stubURL()
        process.arguments = ["--", "/bin/sleep", "3"]
        var environment = ProcessInfo.processInfo.environment
        environment["KITTY_LISTEN_ON"] = address
        environment["PATH"] = environment["PATH"] ?? "/usr/bin:/bin"
        process.environment = environment
        try process.run()
        return process
    }

    /// `KERN_PROCARGS2` is not populated the instant the child is spawned.
    private func waitForEnvironment(of process: Process, keys: Set<String>) throws -> [String: String] {
        let deadline = Date().addingTimeInterval(3)
        repeat {
            if let environment = ProcessTable.environment(for: process.processIdentifier, keys: keys) {
                return environment
            }
            usleep(20_000)
        } while Date() < deadline
        XCTFail("no environment for pid \(process.processIdentifier)")
        return [:]
    }

    private func session(running process: Process) -> SessionSnapshot {
        var session = SessionSnapshot()
        session.source = "pi"
        session.cliPid = process.processIdentifier
        session.cliStartTime = ProcessTable.getProcessStartTime(process.processIdentifier)
        return session
    }

    func testAddressIsReadFromTheCLIProcessWhenTheHookNeverSentIt() throws {
        let address = try makeSocket()
        let process = try spawnStub(listenOn: address)
        child = process
        let environment = try waitForEnvironment(of: process, keys: ["KITTY_LISTEN_ON"])
        XCTAssertEqual(environment["KITTY_LISTEN_ON"], address)

        XCTAssertEqual(TerminalActivator.kittyRemoteControlAddress(for: session(running: process)), address)
    }

    func testTheAddressRecordedByTheHookWins() throws {
        let process = try spawnStub(listenOn: try makeSocket())
        child = process
        let fromHook = try makeSocket()
        var session = session(running: process)
        session.kittyListenOn = fromHook

        XCTAssertEqual(TerminalActivator.kittyRemoteControlAddress(for: session), fromHook)
    }

    /// A pid alone is not the process: with a different start time the pid may
    /// be a reused one, whose environment must not steer the jump.
    func testAReusedPIDIsNotRead() throws {
        let address = try makeSocket()
        let process = try spawnStub(listenOn: address)
        child = process
        _ = try waitForEnvironment(of: process, keys: ["KITTY_LISTEN_ON"])

        var session = session(running: process)
        session.cliStartTime = Date(timeIntervalSince1970: 1)

        XCTAssertNotEqual(TerminalActivator.kittyRemoteControlAddress(for: session), address)
    }

    /// A remote session's pid belongs to its own host; reading a local process
    /// with that number would name an unrelated kitty. Its recorded address is
    /// its host's too, even when a socket of this Mac happens to sit there.
    func testARemoteSessionGetsNoAddress() throws {
        let address = try makeSocket()
        let process = try spawnStub(listenOn: address)
        child = process
        _ = try waitForEnvironment(of: process, keys: ["KITTY_LISTEN_ON"])

        var session = session(running: process)
        session.remoteHostId = "server"
        XCTAssertNil(TerminalActivator.kittyRemoteControlAddress(for: session))

        session.kittyListenOn = try makeSocket()
        XCTAssertNil(TerminalActivator.kittyRemoteControlAddress(for: session))
    }

    /// Only kitty's own kind of address is dialled: a UNIX socket this user
    /// owns. `kitten @ --to` takes the rest too — a host to connect to over
    /// TCP, a descriptor to write to — and a hook's payload says whatever it
    /// likes.
    func testOnlyAUnixSocketThisUserOwnsIsUsed() throws {
        let socket = try makeSocket()
        XCTAssertEqual(TerminalActivator.usableKittySocket(socket), socket)
        XCTAssertEqual(TerminalActivator.usableKittySocket(" \(socket)\n"), socket)

        let socketPath = String(socket.dropFirst("unix:".count))
        let file = NSTemporaryDirectory() + "kitty-file-\(UUID().uuidString.prefix(8))"
        XCTAssertTrue(FileManager.default.createFile(atPath: file, contents: Data()))
        paths.append(file)
        let link = NSTemporaryDirectory() + "kitty-link-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: socketPath)
        paths.append(link)

        for address in [
            nil, "", "unix:", socketPath,
            "tcp:example.com:443", "tcp:localhost:5000", "tcp6:[::1]:5000", "ip:127.0.0.1:5000",
            "fd:3", "unix:@mykitty", "unix:relative/kitty",
            "unix:" + file, "unix:" + link, "unix:" + socketPath + "-gone",
            socket + "\u{0}tail",
        ] {
            XCTAssertNil(TerminalActivator.usableKittySocket(address), "\(address ?? "nil")")
        }
    }

    /// An address the hook recorded that can't be used — kitty quit and took
    /// its socket along, or the payload named something else — does not end
    /// the search: the CLI's environment still names its kitty.
    func testAnUnusableRecordedAddressFallsBackToTheCLI() throws {
        let address = try makeSocket()
        let process = try spawnStub(listenOn: address)
        child = process
        _ = try waitForEnvironment(of: process, keys: ["KITTY_LISTEN_ON"])

        var session = session(running: process)
        for recorded in ["tcp:example.com:443", "fd:5", "unix:/nonexistent/kitty-1"] {
            session.kittyListenOn = recorded
            XCTAssertEqual(TerminalActivator.kittyRemoteControlAddress(for: session), address, recorded)
        }
    }

    /// CodeIsland's own `KITTY_LISTEN_ON` for the length of `body`: what a
    /// CodeIsland started from inside a socket-enabled kitty inherits.
    private func withAppEnvironmentAddress(_ address: String, _ body: () throws -> Void) rethrows {
        let saved = getenv("KITTY_LISTEN_ON").map { String(cString: $0) }
        setenv("KITTY_LISTEN_ON", address, 1)
        defer {
            if let saved { setenv("KITTY_LISTEN_ON", saved, 1) } else { unsetenv("KITTY_LISTEN_ON") }
        }
        try body()
    }

    /// With nothing known of the session's own kitty, the app's inherited
    /// socket is the last thing to try.
    func testTheAppsOwnSocketIsTheLastResort() throws {
        let appAddress = try makeSocket()
        withAppEnvironmentAddress(appAddress) {
            var session = SessionSnapshot()
            session.source = "claude"
            XCTAssertEqual(TerminalActivator.kittyRemoteControlAddress(for: session), appAddress)
        }
        withAppEnvironmentAddress("tcp:example.com:443") {
            XCTAssertNil(TerminalActivator.kittyRemoteControlAddress(for: SessionSnapshot()))
        }
    }

    /// The CLI's environment, read in full, without `KITTY_LISTEN_ON`: its
    /// kitty has no socket. A socket in CodeIsland's own environment would be
    /// some other kitty's — where this session's window id is another window.
    func testACLIWhoseKittyHasNoSocketGetsNoAddress() throws {
        let process = try spawnStub(listenOn: nil)
        child = process
        let environment = try waitForEnvironment(of: process, keys: ["KITTY_LISTEN_ON", "PATH"])
        XCTAssertNil(environment["KITTY_LISTEN_ON"])

        let appAddress = try makeSocket()
        withAppEnvironmentAddress(appAddress) {
            XCTAssertNil(TerminalActivator.kittyRemoteControlAddress(for: session(running: process)))
        }
    }

    /// kitty reads `--match` twice: its query parser splits at spaces and takes
    /// `\\`, `\"`, `\(` and `\)` as its own escapes, then the value is a
    /// regular expression searched in the field. A term must survive both and
    /// still find the folder as written (checked against kitty's parser).
    func testMatchTermsFindTheFolderAsWritten() {
        let cases: [(field: String, text: String, term: String)] = [
            ("cwd", "/Users/me/proj", #"cwd:"/Users/me/proj""#),
            ("cwd", "/Users/me/My Project", #"cwd:"/Users/me/My Project""#),
            ("cwd", "/Users/me/a(b)", #"cwd:"/Users/me/a\\(b\\)""#),
            ("cwd", "/tmp/c++ $x [1].{2}|^?*", #"cwd:"/tmp/c\\+\\+ \\$x \\[1\\]\\.\\{2\\}\\|\\^\\?\\*""#),
            ("cwd", #"/tmp/say"hi"#, #"cwd:"/tmp/say\"hi""#),
            ("cwd", #"/tmp/back\slash"#, #"cwd:"/tmp/back\\\\slash""#),
            ("cwd", "/Users/me/项目", #"cwd:"/Users/me/项目""#),
            ("title", "claude", #"title:"claude""#),
        ]
        for item in cases {
            XCTAssertEqual(TerminalActivator.kittyMatchTerm(item.field, literal: item.text), item.term, item.text)
        }
    }

    /// kitty's own installer leaves kitten inside kitty.app; Homebrew links it.
    /// Both are found, by absolute path, Homebrew's first.
    func testKittenIsFoundInKittyAppToo() {
        XCTAssertTrue(TerminalActivator.kittenCandidates.allSatisfy { $0.hasPrefix("/") })
        let bundled = "/Applications/kitty.app/Contents/MacOS/kitten"
        XCTAssertEqual(TerminalActivator.kittenPath(isExecutable: { $0 == bundled }), bundled)
        let home = NSHomeDirectory() + "/Applications/kitty.app/Contents/MacOS/kitten"
        XCTAssertEqual(TerminalActivator.kittenPath(isExecutable: { $0 == home }), home)
        XCTAssertEqual(
            TerminalActivator.kittenPath(isExecutable: { $0 == bundled || $0 == "/opt/homebrew/bin/kitten" }),
            "/opt/homebrew/bin/kitten"
        )
        XCTAssertNil(TerminalActivator.kittenPath(isExecutable: { _ in false }))
    }

    /// `--match id:` takes the window's number; anything else would be read
    /// as more of kitty's match expression.
    func testOnlyANumberIsAKittyWindowId() {
        XCTAssertEqual(TerminalActivator.kittyWindowNumber("7"), 7)
        XCTAssertEqual(TerminalActivator.kittyWindowNumber(" 12\n"), 12)
        for value in [nil, "", "0", "-1", "kitty-7", "1 or title:x", "1.5"] {
            XCTAssertNil(TerminalActivator.kittyWindowNumber(value), "\(value ?? "nil")")
        }
    }
}
