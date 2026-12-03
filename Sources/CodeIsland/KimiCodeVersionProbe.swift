import AppKit
import Foundation

/// Which Kimi Code is installed, read from its files. Asking `kimi --version`
/// would start it, and starting it can update it and migrate its storage.
///
/// Kimi Code refuses the whole `~/.kimi-code/config.toml` when it names a
/// hook event that release doesn't know, and every copy on the machine reads
/// that one file, so `ConfigInstaller.kimiEvents(for:)` installs only the
/// hooks the oldest copy found has.
enum KimiCodeVersionProbe {
    /// Whether a probe may read a binary afresh. A native build is ~130 MB,
    /// too much to read on the main thread (the Hooks settings page checks
    /// and reinstalls from there), so there a build counts as an earlier
    /// probe read it, and only while it is still that file: one changed
    /// since, or never read, makes the version unknown until a probe off the
    /// main thread reads it. The launch install and the hook repair pass
    /// (every five minutes, and on an app switch at most once a minute:
    /// `AppDelegate.checkAndRepairHooks`) read off the main thread.
    enum Reading {
        case whenChanged
        case cachedOnly
    }

    /// Kimi Code Desktop runs a core of its own, from the 2.x line since the
    /// app's first release (1.4.0), which has every hook.
    static let desktopCoreVersion = "2.0.0"
    static let desktopBundleIds = [
        "com.kimi.code.desktop", "com.kimi.code.desktop.preview", "com.kimi.code.desktop.canary",
    ]

    /// The lowest version among the copies of Kimi Code found: the native
    /// build (`~/.kimi-code/bin/kimi` and other `kimi` commands), the npm
    /// package `@moonshot-ai/kimi-code` (npm, also under the prefix
    /// `~/.npmrc` sets, pnpm, bun, yarn, Homebrew's formula, node version
    /// managers) and Kimi Code Desktop. Nil when none
    /// is found, when a copy that is surely Kimi Code (the native build in
    /// its own folder, a package by that name) can't be read, or when a
    /// `kimi` isn't read as it is now (on the main thread, changed since):
    /// then nobody knows which hooks it takes.
    static func lowestInstalledVersion(
        home: String = NSHomeDirectory(),
        searchPath: String? = ProcessInfo.processInfo.environment["PATH"],
        prefixes: [String] = ["/opt/homebrew", "/usr/local"],
        desktopAppInstalled: () -> Bool = desktopAppInstalled,
        reading: Reading = Thread.isMainThread ? .cachedOnly : .whenChanged,
        fileManager fm: FileManager = .default
    ) -> String? {
        var versions: [String] = []
        var packages = Set<String>()
        // A package found twice (its command, its folder) is read once.
        func addPackage(_ root: String) -> Bool {
            guard packages.insert(root).inserted else { return true }
            guard let version = cachedVersion(of: root + "/package.json", read: versionInPackageJSON) else { return false }
            versions.append(version)
            return true
        }

        // The prefix ~/.npmrc moves npm's global installs to is laid out
        // like Homebrew's: commands in bin, packages in lib/node_modules.
        var prefixes = prefixes
        if let npmPrefix = npmrcPrefix(home: home), !prefixes.contains(npmPrefix) {
            prefixes.append(npmPrefix)
        }

        let ownBuild = resolvedPath(home + "/.kimi-code/bin/kimi")
        var commands = Set<String>()
        for folder in commandFolders(home: home, searchPath: searchPath, prefixes: prefixes) {
            guard let command = resolvedPath(folder + "/kimi"), isRegularFile(command, fm),
                  commands.insert(command).inserted else { continue }
            if let root = packageRoot(containing: command) {
                guard addPackage(root) else { return nil }
                continue
            }
            switch fileReading(of: command, readAfresh: reading == .whenChanged, read: { versionInBinary(atPath: $0) }) {
            case .version(let version):
                versions.append(version)
            case .unknown:
                // Replaced since it was read, by an older Kimi Code maybe:
                // its last reading could name a hook the new copy refuses.
                return nil
            case .noVersion where command == ownBuild:
                return nil
            case .noVersion:
                // Another `kimi` without Kimi Code's build info is not Kimi
                // Code (kimi-cli's Python launcher, say).
                break
            }
        }

        for folder in moduleFolders(home: home, prefixes: prefixes, fileManager: fm) {
            guard let manifest = resolvedPath(folder + "/@moonshot-ai/kimi-code/package.json"),
                  let root = packageRoot(containing: manifest) else { continue }
            guard addPackage(root) else { return nil }
        }

        if versions.isEmpty, desktopAppInstalled() {
            return desktopCoreVersion
        }
        return versions.min { isLower($0, than: $1) }
    }

    /// Where a `kimi` command may be, beyond the app's own PATH (an app
    /// started from the Dock gets /usr/bin:/bin:/usr/sbin:/sbin): Kimi Code's
    /// installer (`~/.kimi-code/bin`, or `<prefix>/bin` with
    /// KIMI_INSTALL_DIR), Homebrew and npm prefixes, a user npm prefix, bun
    /// and yarn.
    static func commandFolders(home: String, searchPath: String?, prefixes: [String]) -> [String] {
        var folders = [home + "/.kimi-code/bin"]
        folders += prefixes.map { $0 + "/bin" }
        folders += [home + "/.local/bin", home + "/.npm-global/bin", home + "/.bun/bin", home + "/.yarn/bin"]
        for folder in (searchPath ?? "").split(separator: ":").map(String.init)
        where folder.hasPrefix("/") && !folders.contains(folder) {
            folders.append(folder)
        }
        return folders
    }

    /// The global `node_modules` folders an `@moonshot-ai/kimi-code` may be
    /// installed in: npm's under each prefix, Homebrew's kimi-code formula,
    /// a user npm prefix, bun, yarn, Volta, and one per node of nvm, fnm
    /// (and its older ~/.fnm), asdf, mise, nodenv and nodebrew, and per pnpm
    /// global store. A keg-only Homebrew node (node@20, @22, @24) needs none
    /// of its own: its npm's builtin npmrc sets the prefix to Homebrew's.
    static func moduleFolders(home: String, prefixes: [String], fileManager fm: FileManager) -> [String] {
        var folders: [String] = []
        for prefix in prefixes {
            folders.append(prefix + "/lib/node_modules")
            folders.append(prefix + "/opt/kimi-code/libexec/lib/node_modules")
        }
        folders += [
            home + "/.npm-global/lib/node_modules",
            home + "/.local/lib/node_modules",
            home + "/.bun/install/global/node_modules",
            home + "/.config/yarn/global/node_modules",
            home + "/.volta/tools/image/packages/@moonshot-ai/kimi-code/lib/node_modules",
        ]
        let versioned: [(String, String)] = [
            (home + "/.nvm/versions/node", "/lib/node_modules"),
            (home + "/Library/Application Support/fnm/node-versions", "/installation/lib/node_modules"),
            (home + "/.local/share/fnm/node-versions", "/installation/lib/node_modules"),
            (home + "/.fnm/node-versions", "/installation/lib/node_modules"),
            (home + "/.nodenv/versions", "/lib/node_modules"),
            (home + "/.nodebrew/node", "/lib/node_modules"),
            (home + "/.asdf/installs/nodejs", "/lib/node_modules"),
            (home + "/.local/share/mise/installs/node", "/lib/node_modules"),
            (home + "/Library/pnpm/global", "/node_modules"),
        ]
        for (parent, suffix) in versioned {
            let names = (try? fm.contentsOfDirectory(atPath: parent)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                folders.append(parent + "/" + name + suffix)
            }
        }
        return folders
    }

    /// The global prefix `~/.npmrc` sets (`npm config set prefix …`), where
    /// npm then puts packages (`lib/node_modules`) and their commands
    /// (`bin`). A leading `~/` and `${HOME}` are expanded, as npm does; a
    /// value left relative or naming another variable is not followed. The
    /// file is read as text; npm is never run.
    static func npmrcPrefix(home: String) -> String? {
        guard let data = FileManager.default.contents(atPath: home + "/.npmrc"), data.count <= 1 << 20,
              let text = String(data: data, encoding: .utf8) else { return nil }
        var prefix: String?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            // Keys after a section header are the section's, not npm's own.
            if line.hasPrefix("[") { break }
            guard !line.hasPrefix("#"), !line.hasPrefix(";"), let equals = line.firstIndex(of: "="),
                  line[..<equals].trimmingCharacters(in: .whitespaces) == "prefix" else { continue }
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
                value = String(value.dropFirst().dropLast())
            }
            value = value.replacingOccurrences(of: "${HOME}", with: home)
            if value.hasPrefix("~/") { value = home + value.dropFirst() }
            while value.count > 1, value.hasSuffix("/") { value.removeLast() }
            // The last one counts, as in npm.
            prefix = value.hasPrefix("/") && !value.contains("${") ? value : nil
        }
        return prefix
    }

    /// The folder of the `@moonshot-ai/kimi-code` package `path` lies in.
    static func packageRoot(containing path: String) -> String? {
        let marker = "/node_modules/@moonshot-ai/kimi-code/"
        guard let range = path.range(of: marker, options: .backwards) else { return nil }
        return String(path[..<range.upperBound].dropLast())
    }

    static func desktopAppInstalled() -> Bool {
        desktopBundleIds.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    // MARK: - Reading a copy

    /// The version an `@moonshot-ai/kimi-code` package.json gives.
    static func versionInPackageJSON(atPath path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path), data.count <= 1 << 20,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["name"] as? String == "@moonshot-ai/kimi-code",
              let version = json["version"] as? String, isVersion(version) else { return nil }
        return version
    }

    private static let buildInfoAnchor = Array("KIMI_BUILD_INFO = {".utf8)
    private static let versionField = Array("version: optionalBuildString(\"".utf8)
    /// What may follow the anchor: whitespace, the field, the version, its quote.
    private static let anchorTail = 32 + 31 + 64 + 1
    /// No native build comes near this; anything bigger is something else.
    private static let largestBinary = 1 << 30

    /// The version a native build carries. Kimi Code's installer puts a Bun
    /// executable at `~/.kimi-code/bin/kimi`, with its JavaScript inside
    /// uncompressed and the build's version in it once, as
    /// `KIMI_BUILD_INFO = {\n\tversion: optionalBuildString("2.8.1"),`
    /// (apps/kimi-code/src/cli/build-info.ts, filled in at build time).
    /// Read in slices with a bounded buffer rather than mapped: the updater
    /// replaces the file, and a mapped file cut short under the reader
    /// crashes it. Nil when there is no such version, or two different ones.
    static func versionInBinary(atPath path: String, chunkSize: Int = 8 << 20) -> String? {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let overlap = buildInfoAnchor.count + anchorTail
        let chunk = max(chunkSize, overlap)
        var buffer = [UInt8](repeating: 0, count: overlap + chunk)
        var kept = 0
        var total = 0
        var found = Set<String>()
        var anchors = 0
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress! + kept, chunk)
            }
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            total += count
            if total > largestBinary { return nil }
            let filled = kept + count
            let atEnd = count == 0
            // Anchors whose tail may run past what was read wait for the next
            // slice, which starts with the last `overlap` bytes of this one.
            let settled = atEnd ? filled : filled - overlap
            buffer.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var from = 0
                while from < settled, anchors < 16,
                      let hit = memmem(base + from, filled - from, buildInfoAnchor, buildInfoAnchor.count) {
                    let offset = base.distance(to: UnsafeRawPointer(hit))
                    guard offset < settled else { break }
                    anchors += 1
                    if let version = version(afterAnchorAt: offset, in: UnsafeRawBufferPointer(rebasing: raw[0..<filled])) {
                        found.insert(version)
                    }
                    from = offset + buildInfoAnchor.count
                }
            }
            if atEnd || anchors >= 16 { break }
            if filled > overlap {
                buffer.withUnsafeMutableBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    memmove(base, base + (filled - overlap), overlap)
                }
                kept = overlap
            } else {
                kept = filled
            }
        }
        return found.count == 1 ? found.first : nil
    }

    private static func version(afterAnchorAt offset: Int, in bytes: UnsafeRawBufferPointer) -> String? {
        var index = offset + buildInfoAnchor.count
        let limit = min(bytes.count, index + anchorTail)
        while index < limit, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        guard index + versionField.count <= limit,
              versionField.indices.allSatisfy({ bytes[index + $0] == versionField[$0] }) else { return nil }
        index += versionField.count
        let start = index
        while index < limit, bytes[index] != UInt8(ascii: "\"") { index += 1 }
        guard index < limit else { return nil }
        let version = String(decoding: bytes[start..<index], as: UTF8.self)
        return isVersion(version) ? version : nil
    }

    // MARK: - Versions

    /// A release's version: digits first, then digits, letters, dots and
    /// the dashes and pluses of a pre-release or a build.
    static func isVersion(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, ("0"..."9").contains(first), text.count <= 64 else { return false }
        return text.unicodeScalars.allSatisfy {
            ("0"..."9").contains($0) || ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ".-+".unicodeScalars.contains($0)
        }
    }

    /// Whether `version` has what `minimum` brought.
    static func version(_ version: String, isAtLeast minimum: String) -> Bool {
        !isLower(version, than: minimum)
    }

    /// Ordered by major.minor.patch; a pre-release (2.9.0-canary.…) comes
    /// before its release, so a hook that release brought is not counted
    /// on in it.
    static func isLower(_ lhs: String, than rhs: String) -> Bool {
        let left = parts(lhs), right = parts(rhs)
        for index in 0..<max(left.numbers.count, right.numbers.count) {
            let l = index < left.numbers.count ? left.numbers[index] : 0
            let r = index < right.numbers.count ? right.numbers[index] : 0
            if l != r { return l < r }
        }
        return left.preRelease && !right.preRelease
    }

    private static func parts(_ version: String) -> (numbers: [Int], preRelease: Bool) {
        let core = version.prefix { $0 != "-" && $0 != "+" }
        let preRelease = version.dropFirst(core.count).hasPrefix("-")
        return (core.split(separator: ".").map { Int($0) ?? 0 }, preRelease)
    }

    // MARK: - Cache

    private struct Stamp: Equatable {
        let size: UInt64
        let modified: Date
    }

    private struct Entry {
        let stamp: Stamp
        let version: String?
    }

    /// Readings by file, kept while its size and modification time hold.
    /// `install()` and `verifyAndRepair()` may probe at once from
    /// detached tasks, and the settings page from the main thread.
    private static var cache: [String: Entry] = [:]
    private static let cacheLock = NSLock()

    /// What a probe knows of the version one file carries.
    enum FileReading: Equatable {
        /// Read as the file is now: this version.
        case version(String)
        /// Read as the file is now: none.
        case noVersion
        /// Not read as the file is now (changed since, or never read, where
        /// it may not be read), or gone.
        case unknown

        init(_ version: String?) {
            self = version.map { .version($0) } ?? .noVersion
        }
    }

    /// The version in `path`, read again only when its size or modification
    /// time changed. Without `readAfresh` a reading counts only while the
    /// file is the one it was read from: a file changed since, or never
    /// read, is `.unknown`, since the copy that replaced it may be older.
    static func fileReading(of path: String, readAfresh: Bool = true, read: (String) -> String?) -> FileReading {
        guard let stamp = stamp(of: path) else { return .unknown }
        cacheLock.lock()
        let entry = cache[path]
        cacheLock.unlock()
        if let entry, entry.stamp == stamp { return FileReading(entry.version) }
        guard readAfresh else { return .unknown }
        let version = read(path)
        cacheLock.lock()
        cache[path] = Entry(stamp: stamp, version: version)
        cacheLock.unlock()
        return FileReading(version)
    }

    /// The version `fileReading(of:readAfresh:read:)` gives; nil for none or
    /// unknown.
    static func cachedVersion(of path: String, readAfresh: Bool = true, read: (String) -> String?) -> String? {
        guard case .version(let version) = fileReading(of: path, readAfresh: readAfresh, read: read) else { return nil }
        return version
    }

    private static func stamp(of path: String) -> Stamp? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)
            + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        return Stamp(size: UInt64(info.st_size), modified: modified)
    }

    private static func isRegularFile(_ path: String, _ fm: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// `path` with every symlink resolved, if it exists.
    private static func resolvedPath(_ path: String) -> String? {
        guard let pointer = realpath(path, nil) else { return nil }
        defer { free(pointer) }
        return String(cString: pointer)
    }
}
