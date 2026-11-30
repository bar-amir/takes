import AppKit
import SwiftUI

/// The language Takes's own menus and screens are shown in. macOS keeps a per-app choice as `AppleLanguages` in the
/// app's own preferences, which is what System Settings › General › Language & Region › Applications writes, so a
/// choice made in either place shows in the other. macOS reads it when the app starts, so a change needs a restart.
enum AppLanguage {
    static let key = "AppleLanguages"

    /// The languages Takes is translated into, as their folder names ("de", "pt-BR").
    static func available(_ bundle: Bundle = .main) -> [String] {
        bundle.localizations.filter { $0 != "Base" }
    }

    /// The language picked for Takes alone, or nil when it follows macOS.
    static func chosen(_ defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier,
                       available: [String] = available()) -> String? {
        guard let domain, let preferred = defaults.persistentDomain(forName: domain)?[key] as? [String], !preferred.isEmpty
        else { return nil }
        return Bundle.preferredLocalizations(from: available, forPreferences: preferred).first
    }

    /// Picks a language for Takes alone, or follows macOS again with nil.
    static func choose(_ code: String?, in defaults: UserDefaults = .standard) {
        if let code {
            defaults.set([code], forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// The language Takes would be shown in when it follows macOS: the first of the Mac's languages it has.
    static func fromMac(available: [String] = available()) -> String? {
        let mac = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String]
        return Bundle.preferredLocalizations(from: available, forPreferences: mac ?? Locale.preferredLanguages).first
    }

    /// The language this run of Takes is shown in. macOS fixes it at launch.
    static let shown = Bundle.main.preferredLocalizations.first

    /// "Deutsch · German": the language's own name, then its name in the language Takes is shown in when that differs.
    static func name(_ code: String) -> String {
        let native = capitalized(Locale(identifier: code).localizedString(forIdentifier: code) ?? code)
        let inUI = shownName(code)
        return native == inUI ? native : "\(native) · \(inUI)"
    }

    /// The language's name in the language Takes is shown in ("German" in English).
    static func shownName(_ code: String) -> String {
        capitalized(Locale(identifier: shown ?? "en").localizedString(forIdentifier: code) ?? code)
    }

    private static func capitalized(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }

    /// Starts Takes again once this copy has quit, so the new copy is never running beside this one.
    static func restart() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                          "sh", String(ProcessInfo.processInfo.processIdentifier), path]
        do {
            try task.run()
        } catch {
            // Without the helper there's nothing to start Takes again, so it stays open rather than vanish.
            NSSound.beep()
            return
        }
        NSApp.terminate(nil)
    }
}

/// Settings › General › App language: Takes's own language, or the Mac's, with a restart once it changes.
struct AppLanguageRow: View {
    // `--snapshot` renders show the default and never change the setting.
    @State private var selection: String = Store.readOnly ? "" : AppLanguage.chosen() ?? ""
    private let available = AppLanguage.available()

    private var options: [(value: String, title: String)] {
        let mac = AppLanguage.fromMac(available: available).map(AppLanguage.shownName) ?? "–"
        return [(value: "", title: String(localized: "Same as macOS · \(mac)"))]
            + available.map { (value: $0, title: AppLanguage.name($0)) }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The language Takes will be shown in after a restart, when that isn't the one it's shown in now.
    private var afterRestart: String? {
        guard !Store.readOnly else { return nil }
        let next = selection.isEmpty ? AppLanguage.fromMac(available: available) : selection
        guard let next, next != AppLanguage.shown else { return nil }
        return next
    }

    var body: some View {
        FormRow(String(localized: "App language"),
                detail: String(localized: "Menus and screens. Also set in System Settings › General › Language & Region.")) {
            MenuPicker(options: options, selection: Binding(get: { selection }, set: { code in
                selection = code
                if !Store.readOnly { AppLanguage.choose(code.isEmpty ? nil : code) }
            }))
        }
        if let next = afterRestart {
            HStack(spacing: 10) {
                Text("Takes switches to \(AppLanguage.name(next)) when it restarts.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Restart now") { AppLanguage.restart() }
                    .buttonStyle(SecondaryButtonStyle(height: 28))
                    .fixedSize()
            }
            .formRowPadding()
        }
    }
}
