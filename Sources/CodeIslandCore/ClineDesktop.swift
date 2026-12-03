import Foundation

/// Cline's desktop app: the Tauri shell in cline/cline
/// apps/examples/desktop-app, identifier `bot.cline.app` (its
/// src-tauri/tauri.conf.json, Cline 0.0.51).
///
/// A Cline hook's bundle id doesn't say whose session it is. The app and the
/// `cline` CLI run their sessions in Cline's Hub, one daemon per machine
/// that whichever of them needs it first starts with its own environment
/// (the app at every launch, through `cline-cli hub ensure`), and every
/// hook a session runs inherits the Hub's environment: "a session's own
/// client identity (desktop, CLI, extension) says nothing about whose build
/// is hosting it" (cline/cline sdk/packages/shared/src/runtime/
/// hub-daemon-env.ts). A Hub the app started gives a CLI session's hooks
/// `__CFBundleIdentifier=bot.cline.app` as it gives the app's own; a Hub a
/// CLI started in a terminal gives the app's sessions that terminal's. What
/// says a session is the app's is its own record in Cline's session store,
/// `source` "desktop", which `ClineDiscovery` reads: only that puts the
/// app's id on a card, and no hook takes it off.
public enum ClineDesktop {
    public static let bundleId = "bot.cline.app"

    /// The bundle a hook's `_term_bundle` leaves on a card that has
    /// `current`, by the hook's source. On a Cline card the app's id from a
    /// hook is the Hub's and is dropped, and a card its record named the
    /// app's keeps that.
    public static func termBundle(afterHook incoming: String, current: String?, source: String?) -> String? {
        guard source == "cline" else { return incoming }
        if current == bundleId || incoming == bundleId { return current }
        return incoming
    }

    /// The bundle a Cline card has once its session's record was read: the
    /// app's id when the record is the app's (`recorded`), and otherwise
    /// none of the app's, whatever put it there before.
    public static func termBundle(afterRecord recorded: String?, current: String?) -> String? {
        if recorded == bundleId { return bundleId }
        return current == bundleId ? nil : current
    }
}
