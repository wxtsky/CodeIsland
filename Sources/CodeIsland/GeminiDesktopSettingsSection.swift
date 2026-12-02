import SwiftUI
import AppKit
import ApplicationServices

/// Hooks-page section for Google's Gemini app. There is no hook to install:
/// the toggle starts or stops the read-only Accessibility monitor
/// (GeminiDesktopMonitor), which needs CodeIsland to have Accessibility
/// access, so the section says when it hasn't.
struct GeminiDesktopSettingsSection: View {
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.trackGeminiDesktop)
    private var trackGeminiDesktop = SettingsDefaults.trackGeminiDesktop
    /// Read when the section appears, when the toggle turns on and when
    /// CodeIsland comes back to the front (from System Settings, say).
    @State private var accessibilityTrusted = true

    var body: some View {
        Section("Gemini Desktop") {
            HStack(spacing: 8) {
                if let icon = geminiIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 20, height: 20)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(l10n["gemini_desktop_tracking"], isOn: $trackGeminiDesktop)
                        .onChange(of: trackGeminiDesktop) { _, enabled in
                            if enabled {
                                // macOS asks once; after that the switch is in System Settings.
                                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                                accessibilityTrusted = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
                            }
                            (NSApp.delegate as? AppDelegate)?.updateGeminiMonitor()
                        }
                    Text(l10n["gemini_desktop_tracking_detail"])
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            if trackGeminiDesktop && !accessibilityTrusted {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(l10n["gemini_desktop_ax_needed"])
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(l10n["gemini_desktop_ax_open"], action: Self.openAccessibilitySettings)
                }
            }
        }
        .onAppear { accessibilityTrusted = AXIsProcessTrusted() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AXIsProcessTrusted()
        }
    }

    private var geminiIcon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GeminiDesktop.bundleID) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    private static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
