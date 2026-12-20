import AVFoundation
import AppKit
import SwiftUI

/// Settings › General: how the panel opens, the clipboard, dictation, the app's language and what macOS has allowed.
struct GeneralTab: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var monitor = SetupMonitor.shared
    @State private var suggestions: [KeyCombo] = []
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?

    /// Who else has the summon hotkey, or nil when it's Takes's alone.
    private var hotKeyOwner: String? {
        let combo = store.settings.summonHotKey
        if monitor.takenHotKeys.contains(combo) { return HotKeyChoice.owner(of: combo) }
        if let preset = store.presets.first(where: { $0.hotKey == combo }) { return String(localized: "the preset “\(preset.name)”") }
        return nil
    }

    var body: some View {
        SettingsPage {
            FormSection(String(localized: "Opening Takes")) {
                FormRow(String(localized: "Hotkey")) {
                    HotKeyRecorder(combo: Binding(get: { store.settings.summonHotKey },
                                                  set: { if let combo = $0 { store.settings.summonHotKey = combo } }),
                                   allowClear: false, height: 28)
                }
                if let hotKeyOwner {
                    HotKeyTakenCallout(combo: store.settings.summonHotKey, owner: hotKeyOwner, suggestions: suggestions) {
                        store.settings.summonHotKey = $0
                    }
                    .formRowPadding()
                }
                FormDivider()
                FormRow(String(localized: "Open the panel"),
                        detail: String(localized: "Wherever it opens, it moves aside rather than cover the text box."), alignment: .top) {
                    PanelPositionPicker(selection: $store.settings.panelPosition)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Open the panel")
                        .accessibilityValue(store.settings.panelPosition.label)
                }
                FormDivider()
                FormRow(String(localized: "Start with")) {
                    MenuPicker(options: Prefill.allCases.map { (value: $0, title: $0.label) }, selection: $store.settings.prefill)
                }
            }

            FormSection(String(localized: "Clipboard"), footer: String(localized: "In the panel, ⌘J adds what you're replying to and ⇧⌘V uses the clipboard. Context isn't kept in history.")) {
                FormToggle(String(localized: "Put my clipboard back after pasting"), isOn: $store.settings.restoreClipboard)
                FormDivider()
                ReplyContextSettings()
            }

            DictationSettings()

            FormSection(header: String(localized: "System")) {
                AppLanguageRow()
                FormDivider()
                FormToggle(String(localized: "Open Takes when I log in"), isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                FormDivider()
                FormToggle(String(localized: "Keep the menu bar icon visible"),
                           detail: String(localized: "Moves it to the right end, by the clock, so a busy menu bar or the notch doesn't hide it."),
                           isOn: $store.settings.pinMenuBarIcon)
                FormDivider()
                FormRow(String(localized: "Permissions")) { PermissionsStatus() }
            } footer: {
                if let launchAtLoginError { Text(launchAtLoginError).foregroundStyle(Theme.avoidText) }
            }
        }
        .onAppear { refreshSuggestions(); launchAtLogin = LaunchAtLogin.isEnabled }
        .onChange(of: monitor.takenHotKeys) { _, _ in refreshSuggestions() }
        .onChange(of: store.settings.summonHotKey) { _, _ in refreshSuggestions() }
    }

    private func refreshSuggestions() {
        suggestions = HotKeyChoice.suggestions(current: store.settings.summonHotKey,
                                               taken: monitor.takenHotKeys + store.presets.compactMap(\.hotKey))
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            try LaunchAtLogin.set(on)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = LaunchAtLogin.explain(error)
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }
}

/// Under the hotkey row while someone else has it: whose it is, that it doesn't open Takes, and free ones to pick.
struct HotKeyTakenCallout: View {
    let combo: KeyCombo
    let owner: String
    let suggestions: [KeyCombo]
    let pick: (KeyCombo) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.avoidText)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(combo.inline) doesn't open Takes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.avoidText)
                    Text(String(localized: "Also used by \(owner). Pick another, or turn that one off."))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.controlText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HotKeySuggestionChips(suggestions: suggestions, pick: pick)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.avoidFill))
        .accessibilityElement(children: .contain)
    }
}

/// "✓ Accessibility · ✓ Microphone  Check…": what macOS allows Takes, with a link to the setup window.
struct PermissionsStatus: View {
    @ObservedObject var monitor = SetupMonitor.shared

    var body: some View {
        HStack(spacing: 10) {
            item(String(localized: "Accessibility"), state: monitor.accessibility ? .allowed : .denied)
            Text("·").foregroundStyle(Theme.tertiaryText)
            item(String(localized: "Microphone"), state: microphone)
            Button("Check…") { SetupWindowController.shared.show() }
                .buttonStyle(FormLinkButtonStyle())
                .accessibilityHint("Opens setup and permissions")
                .padding(.leading, 4)
        }
        .font(.system(size: 12.5))
    }

    private enum Access { case allowed, denied, notAsked }

    private var microphone: Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    private func item(_ name: String, state: Access) -> some View {
        let (symbol, color): (String, Color) = switch state {
        case .allowed: ("checkmark", Theme.doText)
        case .denied: ("xmark", Theme.avoidText)
        case .notAsked: ("minus", Theme.secondaryText)
        }
        return HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(name)
        }
        .foregroundStyle(color)
        .fixedSize()
        .help(state == .notAsked ? String(localized: "\(name): macOS asks the first time it's needed.")
              : state == .allowed ? String(localized: "\(name): allowed") : String(localized: "\(name): off"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state == .allowed ? String(localized: "\(name): allowed")
                            : state == .denied ? String(localized: "\(name): off") : String(localized: "\(name): not asked yet"))
    }
}
