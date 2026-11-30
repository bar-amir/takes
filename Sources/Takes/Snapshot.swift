import AppKit
import SwiftUI

/// `Takes --snapshot <folder>` renders every screen with sample data to PNGs, for checking the UI
/// without driving another app.
@MainActor
enum Snapshot {
    static func run(arguments: [String]) {
        // First, before anything touches the store: a snapshot changes settings in memory to show other states, and
        // runs in distributed builds too. It must never write the user's files or read their Keychain items.
        Store.readOnly = true
        let folder = arguments.firstIndex(of: "--snapshot").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            ?? FileManager.default.temporaryDirectory.path
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let draft = "ya thursday works but i need the specs by wed eod otherwise qa slips again, also can someone own the release notes this time"
        let takes = [
            "Thursday works for me. One ask: I need the specs by Wednesday EOD, otherwise QA slips again. Also, can someone own the release notes this time?",
            "Sure, Thursday it is. I'll need the specs by Wednesday EOD so QA doesn't slip again. Could someone take the release notes this round?",
            "Thursday's fine as long as specs land by Wed EOD (QA slipped last time without them).",
        ]

        func model() -> PanelModel {
            let model = PanelModel()
            model.reset(focus: FocusSnapshot(app: nil, text: draft, source: .field, caretRect: nil), presetID: Store.shared.presets.first?.id)
            model.previewAppName = "Slack"
            model.previewAppURL = AppGlyph.url(forBundleID: "com.tinyspeck.slackmacgap")
            return model
        }

        let compose = model()
        render(PanelRootView(model: compose), size: CGSize(width: 720, height: ComposeView.height), to: url.appendingPathComponent("1-compose.png"))

        let picker = model()
        picker.openPicker()
        picker.highlighted = 0
        render(PanelRootView(model: picker), size: CGSize(width: 800, height: 560), to: url.appendingPathComponent("2-presets.png"))

        let streaming = model()
        streaming.screen = .takes
        streaming.sourceDraft = draft
        streaming.running = true
        streaming.takes = Array(takes.prefix(2)) + ["Thursday's fine as long as specs land"]
        streaming.changesShown = [1]
        render(PanelRootView(model: streaming), size: CGSize(width: 1060, height: fittedHeight(streaming)), to: url.appendingPathComponent("3-takes-streaming.png"))

        let retrying = model()
        retrying.screen = .takes
        retrying.sourceDraft = draft
        retrying.takeCount = 1
        retrying.running = true
        retrying.startedAt = Date().addingTimeInterval(-14.2)
        retrying.retry = EngineRetry(attempt: 2, maxAttempts: 10, status: 429)
        render(PanelRootView(model: retrying), size: CGSize(width: 720, height: fittedHeight(retrying)), to: url.appendingPathComponent("3-takes-retrying.png"))

        let done = model()
        done.screen = .takes
        done.sourceDraft = draft
        done.takes = takes
        done.changesShown = [1]
        done.timing = "first words 1.3 s · all takes 2.8 s"
        render(PanelRootView(model: done), size: CGSize(width: 1060, height: fittedHeight(done)), to: url.appendingPathComponent("4-takes.png"))

        let signedOut = model()
        signedOut.screen = .takes
        signedOut.sourceDraft = draft
        signedOut.error = ClaudeCodeEngine.signedOutMessage
        render(PanelRootView(model: signedOut), size: CGSize(width: 1060, height: fittedHeight(signedOut)), to: url.appendingPathComponent("4-takes-signed-out.png"))

        renderSettings(to: url)
        // Fixed state: a snapshot never checks this Mac's Accessibility access or its Claude Code.
        let signedIn = ClaudeCodeEngine.Status(found: true, signedIn: true, plan: "max", version: "2.1.310")
        let setup = SetupView(monitor: SetupMonitor(accessibility: true, engine: .ready("Claude Code signed in · Max plan"), claudeCode: signedIn),
                              onDone: {})
        render(setup, size: NSHostingView(rootView: setup).fittingSize, to: url.appendingPathComponent("6-setup.png"))
        runLocalModels(to: url)
        runProviders(to: url)
        runChatGPT(to: url)
        instantMode(to: url)
        renderProofread(to: url)
        presetGallery(to: url, draft: draft)
        renderReplyContext(to: url)
        renderToneCheck(to: url)
        renderCoach(to: url)
        renderPanel(to: url)
        dictation(to: url)
        renderOnboarding(to: url)
        renderPresetOptions(to: url)
        renderPerTakeInstructions(to: url)
        render(MenuBarPreview(), size: CGSize(width: 360, height: 120), to: url.appendingPathComponent("7-menu-bar.png"))
        print("Wrote snapshots to \(url.path)")
    }

    /// The height the takes screen asks the panel for, as `PanelController` would size it.
    static func fittedHeight(_ model: PanelModel, width: CGFloat = 1060) -> CGFloat {
        var height: CGFloat = 520
        model.onContentHeight = { height = $0 }
        _ = bitmap(of: PanelRootView(model: model), size: CGSize(width: width, height: 520))
        return height.rounded(.up)
    }

    static func render<V: View>(_ view: V, size: CGSize, to url: URL) {
        try? bitmap(of: view, size: size)?.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Draws a view offscreen in light mode at `size` points.
    static func bitmap<V: View>(of view: V, size: CGSize) -> NSBitmapImageRep? {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .light))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFrontRegardless()
        // Let SwiftUI lay out and AppKit views draw.
        for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        defer { window.orderOut(nil) }
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }
}

/// The menu-bar icon on a light and a dark menu bar, with and without the setup dot.
private struct MenuBarPreview: View {
    var body: some View {
        VStack(spacing: 0) {
            strip(background: Color(hex: "#E9E7E1"), foreground: .black)
            strip(background: Color(hex: "#262626"), foreground: .white)
        }
    }

    private func strip(background: Color, foreground: Color) -> some View {
        HStack(spacing: 22) {
            Spacer()
            Image(systemName: "wifi")
            Image(nsImage: BrandMark.menuBarImage(alert: false)).renderingMode(.template)
            Image(nsImage: BrandMark.menuBarImage(alert: true)).renderingMode(.template)
            Text("Thu 29 Oct  13:20").font(.system(size: 13))
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
    }
}
