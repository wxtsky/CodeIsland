import AppKit
import Darwin
import SwiftUI

/// Settings window that preserves standard Edit (`⌘C`/`⌘V`/`⌘X`/`⌘A`/`⌘Z`/`⇧⌘Z`)
/// and window (`⌘W`/`⌘M`) key equivalents while the app remains in `.accessory`
/// activation policy (avoiding `.regular`'s permanent offscreen menu-bar
/// replicant windows and `CABackingStore` allocations).
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) {
            return true
        }
        guard event.type == .keyDown,
              let chars = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            switch chars {
            case "w":
                performClose(nil)
                return true
            case "m":
                performMiniaturize(nil)
                return true
            case "c":
                return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            case "v":
                return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
            case "x":
                return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
            case "a":
                return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
            case "z":
                return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
            default:
                return false
            }
        }
        if flags == [.command, .shift], chars == "z" {
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
        }
        return false
    }
}

@MainActor
class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    weak var appState: AppState?

    private var closeObserver: NSObjectProtocol?
    private var postCloseCleanupTask: Task<Void, Never>?

    private func clearCloseObserver() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
    }

    func show() {
        postCloseCleanupTask?.cancel()
        postCloseCleanupTask = nil

        // Stay in `.accessory` activation policy: switching to `.regular`
        // permanently materializes offscreen NSMenuBarReplicantWindows and
        // ~28 CABackingStores that macOS never tears down on revert.
        if let window = window {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let settingsView = SettingsView(appState: appState)
        let hostingView = NSHostingView(rootView: settingsView)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenW = screen?.frame.width ?? 1440
        let screenH = screen?.frame.height ?? 900
        let winW = min(660, screenW * 0.5)
        let winH = min(540, screenH * 0.6)

        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: winW, height: winH),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .visible
        window.title = L10n.shared["settings_title"]
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hostingView
        window.contentMinSize = NSSize(width: min(560, screenW * 0.4), height: min(420, screenH * 0.4))
        window.toolbar = nil
        window.center()
        window.isReleasedWhenClosed = false
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)

        // Detach SwiftUI hosting hierarchy synchronously before releasing the
        // window, then reclaim transient caches + malloc pages once AppKit
        // completes close teardown.
        clearCloseObserver()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] note in
            let closingWindow = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self else { return }
                self.clearCloseObserver()
                let target = closingWindow ?? self.window
                target?.contentViewController = nil
                target?.contentView = nil
                if self.window === target {
                    self.window = nil
                }
                self.postCloseCleanupTask?.cancel()
                self.postCloseCleanupTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    guard self?.window == nil else {
                        self?.postCloseCleanupTask = nil
                        return
                    }
                    NotificationCenter.default.post(name: .codeIslandReleaseTransientMemory, object: nil)
                    Darwin.malloc_zone_pressure_relief(nil, 0)
                    // Second pass after AppKit/CoreAnimation/SwiftUI window
                    // teardown and autorelease pools have fully drained.
                    try? await Task.sleep(for: .milliseconds(1200))
                    guard !Task.isCancelled else { return }
                    self?.postCloseCleanupTask = nil
                    guard self?.window == nil else { return }
                    Darwin.malloc_zone_pressure_relief(nil, 0)
                }
            }
        }

        self.window = window
    }

    static func bundleAppIcon() -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        image.size = NSSize(width: 256, height: 256)
        return image
    }
}
