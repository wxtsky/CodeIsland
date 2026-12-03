import Foundation
import Security

/// Copilot CLI's native binary as GitHub ships it: signed with GitHub's
/// Developer ID (`codesign -dv` on the install script's binary of
/// 1.0.119 and on npm's `@github/copilot-darwin-arm64`: "Identifier=copilot",
/// "Authority=Developer ID Application: GitHub (VEKTX9H2N7)"). AWS's Copilot
/// CLI, which goes in the same folder, isn't.
enum CopilotBinary {
    /// GitHub's Developer ID team.
    static let gitHubTeamID = "VEKTX9H2N7"

    private struct Stamp: Equatable {
        let size: UInt64
        let modified: Date
        let inode: UInt64
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var verdicts: [String: (stamp: Stamp, signed: Bool)] = [:]

    /// Whether the file at a path carries a valid signature that chains to
    /// Apple and names GitHub's team. Only the signature itself is checked,
    /// not every page of the binary: what matters is whose it is. Each
    /// file's answer is kept until it changes.
    static func isSignedByGitHub(path: String) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date else { return false }
        let stamp = Stamp(
            size: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
            modified: modified,
            inode: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        )
        lock.lock()
        let known = verdicts[path]
        lock.unlock()
        if let known, known.stamp == stamp { return known.signed }

        let signed = checkSignature(path: path)
        lock.lock()
        verdicts[path] = (stamp, signed)
        lock.unlock()
        return signed
    }

    private static func checkSignature(path: String) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(gitHubTeamID)\""
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
    }
}
