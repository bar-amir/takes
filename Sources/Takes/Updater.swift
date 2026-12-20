import AppKit
import Sparkle

/// Automatic updates through Sparkle. Only release builds carry a feed URL and public key in
/// Info.plist, so development builds never touch the release channel.
@MainActor
final class Updater {
    static let shared = Updater()
    private(set) var controller: SPUStandardUpdaterController?
    /// The updater was started: from here Sparkle may ask whether to check automatically.
    private(set) var started = false

    var isAvailable: Bool { controller != nil }

    /// How long after onboarding closes Sparkle starts, so its question doesn't land on the welcome popover.
    static let delayAfterOnboarding: TimeInterval = 10

    func start() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        // Sparkle asks the user on the second launch whether to check automatically
        // (PRIVACY.md promises to ask before anything new leaves the Mac). Moving Takes to Applications during
        // onboarding is a second launch, so the updater waits until onboarding is out of the way.
        // The app calls `startIfReady` once launch has opened onboarding, or not.
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// Starts the updater once onboarding is finished or its window is closed; before that, nothing.
    func startIfReady(after delay: TimeInterval = 0) {
        guard let controller, !started,
              Self.shouldStart(onboardingUnfinished: Onboarding.shouldShow(Store.shared.settings),
                               onboardingOpen: OnboardingWindowController.shared.isVisible
                                   || OpeningWindowController.shared.isVisible) else { return }
        started = true
        guard delay > 0 else { return controller.startUpdater() }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            controller.startUpdater()
        }
    }

    /// Sparkle's question waits while onboarding is unfinished and on screen.
    nonisolated static func shouldStart(onboardingUnfinished: Bool, onboardingOpen: Bool) -> Bool {
        !onboardingUnfinished || !onboardingOpen
    }
}
