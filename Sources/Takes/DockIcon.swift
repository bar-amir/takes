import AppKit

/// Takes is a menu-bar app, with no Dock icon. While one of its ordinary windows is open (Settings, onboarding),
/// it gets one: clicking another app leaves the window behind it, and without the icon (or a ⌘Tab entry) there'd
/// be no way back. The icon stays while any of those windows is open.
@MainActor
final class DockIcon {
    static let shared = DockIcon()

    /// The windows open now that want the icon ("settings", "onboarding").
    private(set) var reasons: Set<String> = []
    /// Sets the app's activation policy; tests pass a fake.
    var apply: (NSApplication.ActivationPolicy) -> Void = { NSApp.setActivationPolicy($0) }

    func show(for reason: String) {
        reasons.insert(reason)
        apply(.regular)
    }

    func hide(for reason: String) {
        guard reasons.remove(reason) != nil, reasons.isEmpty else { return }
        // Back to a menu-bar-only app.
        apply(.accessory)
    }
}
