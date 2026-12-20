import XCTest
@testable import Takes

/// Signing in to Claude from onboarding (found on a clean macOS 15, 2026-12-20): Takes notices the finished sign-in
/// by itself and comes back in front, and never opens a second sign-in when Claude Code is already signed in.
/// Sparkle's question about automatic checks waits until onboarding is out of the way.
@MainActor
final class ClaudeSignInWatchTests: XCTestCase {
    private var launches = 0
    private var refreshed = 0
    private var broughtForward = 0
    private var checks = 0

    private func makeModel(answers: @escaping (Int) -> ClaudeCodeEngine.Status.State?) -> OnboardingModel {
        let model = OnboardingModel(progress: OnboardingProgress(step: .engine, history: [.accessibility]),
                                    conditions: OnboardingConditions(accessibility: true, privacyAccepted: true))
        model.installer = ClaudeInstaller()
        model.engineChosen = true
        model.engineKind = .claudeCode
        model.claudeState = .signedOut
        model.signInPollInterval = 0.01
        model.checkClaude = { [unowned self] in
            checks += 1
            return answers(checks)
        }
        model.launchSignIn = { [unowned self] in launches += 1 }
        model.refreshEngine = { [unowned self] in refreshed += 1 }
        model.bringForward = { [unowned self] in broughtForward += 1 }
        return model
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    func testNoSecondSignInWhenClaudeIsAlreadySignedIn() async {
        // The page still says signed out, from before the browser sign-in finished.
        let model = makeModel { _ in .ready }
        model.openSignIn()
        await waitUntil { self.refreshed == 1 }
        XCTAssertEqual(launches, 0, "The authorize page isn't opened again")
        XCTAssertEqual(model.claudeState, .ready)
        XCTAssertFalse(model.signInOpened)
    }

    func testAFinishedSignInIsNoticedWithoutAClick() async {
        let model = makeModel { $0 < 4 ? .signedOut : .ready }
        model.openSignIn()
        await waitUntil { model.signInOpened }
        XCTAssertEqual(launches, 1)
        await waitUntil { self.broughtForward == 1 }
        XCTAssertEqual(broughtForward, 1, "Onboarding comes back in front of the browser")
        XCTAssertFalse(model.signInOpened)
        XCTAssertEqual(model.claudeState, .ready)
        XCTAssertEqual(refreshed, 1, "The saved engine is checked, which moves the step on")
        let seen = checks
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(checks, seen, "Watching stops once signed in")
    }

    func testTheSavedEngineSeeingItFirstEndsTheWait() async {
        let model = makeModel { _ in .signedOut }
        model.openSignIn()
        await waitUntil { model.signInOpened }
        model.claudeState = .ready
        await waitUntil { self.broughtForward == 1 }
        XCTAssertFalse(model.signInOpened)
    }

    func testComingBackToTakesAsksAtOnce() async {
        var signedIn = false
        let model = makeModel { _ in signedIn ? .ready : .signedOut }
        model.signInPollInterval = 60
        model.openSignIn()
        await waitUntil { model.signInOpened }
        signedIn = true
        model.appBecameActive()
        await waitUntil { self.broughtForward == 1 }
        XCTAssertFalse(model.signInOpened)
        XCTAssertEqual(refreshed, 1)
    }

    func testWatchingStopsAfterTheLimit() async {
        let model = makeModel { _ in .signedOut }
        model.signInWaitLimit = 0.05
        model.openSignIn()
        await waitUntil { model.signInOpened }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let seen = checks
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(checks, seen, "No more checks after the limit")
        XCTAssertEqual(broughtForward, 0)
        XCTAssertTrue(model.signInOpened, "The page still says to finish in the browser")
    }

    func testADoublePressOpensOneSignIn() async {
        let model = makeModel { _ in .signedOut }
        model.openSignIn()
        model.openSignIn()
        await waitUntil { model.signInOpened }
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(launches, 1)
    }

    func testPickingClaudeReadsItsStateAgain() async {
        // Another engine is saved, so nothing has been watching Claude Code since the sign-in.
        let model = makeModel { _ in .ready }
        model.engineChosen = false
        model.savedEngineChanged(.apiKey, needsChoice: false, status: .problem("No API key saved yet"))
        model.choose(.claudeCode)
        await waitUntil { model.claudeState == .ready }
        XCTAssertEqual(model.claudeState, .ready)
        XCTAssertEqual(model.primaryTitle, "Continue", "Not Sign in to Claude")
        XCTAssertEqual(launches, 0)
    }

    func testQuickInstallGoesOnWhenClaudeIsAlreadyInstalled() async {
        // Installed in Terminal meanwhile, and signed out: sign-in opens instead of the installer.
        let model = makeModel { _ in .signedOut }
        model.claudeState = .notInstalled
        model.runClaude(.install)
        await waitUntil { self.launches == 1 }
        XCTAssertEqual(launches, 1)
        XCTAssertTrue(model.claudeInstalled)
        XCTAssertEqual(model.installer.state.isBusy, false)
    }

    func testComingBackRereadsClaudeWhileAnotherEngineIsSaved() async {
        let model = makeModel { _ in .ready }
        model.engineChosen = false
        model.savedEngineChanged(.apiKey, needsChoice: false, status: .problem("No API key saved yet"))
        model.choose(.claudeCode)
        await waitUntil { model.claudeState == .ready }
        model.claudeState = .signedOut
        model.appBecameActive()
        await waitUntil { model.claudeState == .ready }
        XCTAssertEqual(model.claudeState, .ready)
        XCTAssertEqual(launches, 0)
    }

    // MARK: Sparkle

    func testTheUpdateQuestionWaitsForOnboarding() {
        XCTAssertFalse(Updater.shouldStart(onboardingUnfinished: true, onboardingOpen: true), "Not over onboarding")
        XCTAssertTrue(Updater.shouldStart(onboardingUnfinished: true, onboardingOpen: false), "Closed: it can ask")
        XCTAssertTrue(Updater.shouldStart(onboardingUnfinished: false, onboardingOpen: false))
        XCTAssertTrue(Updater.shouldStart(onboardingUnfinished: false, onboardingOpen: true))
    }
}
