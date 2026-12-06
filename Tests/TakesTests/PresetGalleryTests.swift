import XCTest
@testable import Takes

final class PresetGalleryTests: XCTestCase {
    func testFreshInstallGetsStarters() {
        let presets = PresetGallery.initialPresets(existingUser: false)
        XCTAssertEqual(presets.map(\.name), PresetGallery.starters.map(\.name))
        XCTAssertEqual(presets.map(\.galleryID), PresetGallery.starters.map(\.id))
        XCTAssertTrue(presets.allSatisfy { !$0.id.hasPrefix("gallery.") }, "Starters are installed as copies")
    }

    /// Someone upgrading without a presets file keeps what they were seeing: no surprise additions.
    func testExistingUserKeepsTheOldDefaults() {
        let presets = PresetGallery.initialPresets(existingUser: true)
        XCTAssertEqual(presets.map(\.id), Store.defaultPresets.map(\.id))
        XCTAssertTrue(presets.allSatisfy { $0.galleryID == nil })
    }

    func testAddingMakesAnIndependentCopy() {
        var presets: [Preset] = []
        let added = PresetGallery.addCopy(of: PresetGallery.direct, to: &presets)
        XCTAssertEqual(presets.map(\.id), [added.id])
        XCTAssertNotEqual(presets[0].id, PresetGallery.direct.id)
        XCTAssertEqual(presets[0].galleryID, PresetGallery.direct.id)
        XCTAssertNil(presets[0].hotKey)

        presets[0].instruction = "Edited"
        presets[0].dos.append("Mine")
        XCTAssertNotEqual(PresetGallery.direct.instruction, "Edited", "Editing the copy leaves the template alone")
        XCTAssertFalse(PresetGallery.direct.dos.contains("Mine"))
        XCTAssertTrue(PresetGallery.isAdded(PresetGallery.direct, in: presets), "Still added after renaming fields")
    }

    /// A ready-made preset can be added again from the gallery. The second copy gets a name of its own and no apps,
    /// so the first one stays the one picked automatically in Slack.
    func testAddingAgainMakesANumberedCopyWithoutApps() {
        var presets: [Preset] = []
        let first = PresetGallery.addCopy(of: PresetGallery.slack, to: &presets)
        let second = PresetGallery.addCopy(of: PresetGallery.slack, to: &presets)
        let third = PresetGallery.addCopy(of: PresetGallery.slack, to: &presets)
        XCTAssertEqual(presets.map(\.name), [PresetGallery.slack.name, "\(PresetGallery.slack.name) 2", "\(PresetGallery.slack.name) 3"])
        XCTAssertEqual(first.apps, PresetGallery.slack.apps)
        XCTAssertTrue(second.apps.isEmpty)
        XCTAssertTrue(third.apps.isEmpty)
        XCTAssertEqual(Set(presets.map(\.id)).count, 3)
        XCTAssertEqual(second.galleryID, PresetGallery.slack.id)
    }

    /// A preset with the same name from an older version counts as added, so the copy is numbered.
    func testSameNameCountsAsAdded() {
        var presets = Store.defaultPresets
        XCTAssertTrue(PresetGallery.isAdded(PresetGallery.shorter, in: presets))
        let copy = PresetGallery.addCopy(of: PresetGallery.shorter, to: &presets)
        XCTAssertEqual(copy.name, "\(PresetGallery.shorter.name) 2")
    }

    func testTwoCopiesNeverShareAnID() {
        XCTAssertNotEqual(PresetGallery.copy(of: PresetGallery.slack).id, PresetGallery.copy(of: PresetGallery.slack).id)
    }

    func testAllGalleryPresetsAreValid() {
        let all = PresetGallery.all
        XCTAssertTrue((14...16).contains(all.count))
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "Unique ids")
        XCTAssertEqual(Set(all.map { $0.name.lowercased() }).count, all.count, "Unique names")
        for preset in all {
            XCTAssertTrue(preset.id.hasPrefix("gallery.") || preset.id.hasPrefix("builtin."), preset.name)
            XCTAssertFalse(preset.name.isEmpty)
            XCTAssertGreaterThan(preset.instruction.count, 40, preset.name)
            XCTAssertFalse(preset.dos.isEmpty, preset.name)
            XCTAssertFalse(preset.avoid.isEmpty, preset.name)
            XCTAssertTrue(Preset.colors.contains(preset.colorHex), preset.name)
            XCTAssertTrue((1...5).contains(preset.takes), preset.name)
            XCTAssertTrue(Models.all.contains { $0.id == preset.model }, preset.name)
            XCTAssertTrue(Models.efforts.contains(preset.effort), preset.name)
            XCTAssertNil(preset.hotKey, preset.name)
            XCTAssertNil(preset.galleryID, preset.name)
            XCTAssertFalse(PresetGallery.blurb(for: preset).isEmpty, preset.name)
            XCTAssertFalse((preset.instruction + preset.dos.joined() + preset.avoid.joined()).contains("—"), "No em dashes: \(preset.name)")
        }
        let starterIDs = Set(PresetGallery.starters.map(\.id))
        XCTAssertTrue(starterIDs.isSubset(of: Set(all.map(\.id))))
    }

    func testUntouchedNewPreset() {
        let blank = Preset(name: "New preset", colorHex: "#2F55E0", instruction: "Rewrite my draft so it is clear and natural.")
        var preset = blank
        preset.id = "other"
        XCTAssertTrue(PresetGallery.isUntouchedNew(preset, blank: blank))
        preset.dos = ["Be brief"]
        XCTAssertFalse(PresetGallery.isUntouchedNew(preset, blank: blank))
    }

    /// Presets saved before `galleryID` existed still load.
    func testOldPresetsDecode() throws {
        let old = ##"[{"id":"a","name":"Mine","colorHex":"#2F55E0","instruction":"Do it","dos":[],"avoid":[],"examples":[],"language":"sameAsDraft","length":"any","apps":[],"takes":2,"model":"claude-sonnet-5-5","effort":"low"}]"##
        let presets = try JSONDecoder().decode([Preset].self, from: Data(old.utf8))
        XCTAssertEqual(presets.first?.name, "Mine")
        XCTAssertNil(presets.first?.galleryID)
        let copy = PresetGallery.copy(of: PresetGallery.email)
        let decoded = try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(copy))
        XCTAssertEqual(decoded.galleryID, PresetGallery.email.id)
    }

    @MainActor
    func testPickerBrowseRow() {
        let model = PanelModel()
        model.browseRowLimit = .max
        model.filter = ""
        XCTAssertTrue(model.showsBrowseRow)
        model.highlighted = model.filteredPresets.count
        XCTAssertTrue(model.browseRowHighlighted)
        XCTAssertNil(model.highlightedPreset)
        var opened = false
        model.onOpenGallery = { opened = true }
        model.chooseHighlighted()
        XCTAssertTrue(opened)

        model.browseRowLimit = 0
        model.highlighted = 0
        XCTAssertFalse(model.showsBrowseRow, "Hidden once the user has plenty of presets")
        model.filter = "zzz no preset matches this"
        XCTAssertTrue(model.showsBrowseRow, "Offered when the filter matches nothing")
        model.moveHighlight(1)
        XCTAssertTrue(model.browseRowHighlighted)
    }
}

/// On a fresh install the starters follow the common apps on the Mac.
final class StarterAppsTests: XCTestCase {
    private func starters(_ installed: Set<String>) -> [Preset] {
        PresetGallery.starters(languages: ["en"], installed: { installed.contains($0) })
    }

    private func preset(_ id: String, in presets: [Preset]) -> Preset? { presets.first { $0.id == id } }

    func testNothingInstalledKeepsTheUsualStarters() {
        let presets = starters([])
        XCTAssertEqual(presets.map(\.id), [PresetGallery.slack, .proofread, PresetGallery.email, PresetGallery.shorter,
                                           PresetGallery.friendlier].map(\.id))
        XCTAssertEqual(preset(PresetGallery.slack.id, in: presets)?.name, PresetGallery.slack.name)
        XCTAssertEqual(preset(PresetGallery.email.id, in: presets)?.apps.filter { !$0.isSite }.map(\.bundleID), ["com.apple.mail"])
        XCTAssertTrue(preset(PresetGallery.email.id, in: presets)?.apps.contains { $0.name == "Gmail" } ?? false, "Websites need no app")
    }

    func testAIAppsAddPromptForAI() {
        let presets = starters(["com.openai.chat", "com.anthropic.claudefordesktop"])
        let prompt = preset(PresetGallery.promptForAI.id, in: presets)
        XCTAssertEqual(prompt?.apps.filter { !$0.isSite }.map(\.name), ["ChatGPT", "Claude"])
        XCTAssertTrue(prompt?.apps.contains { $0.name == "ChatGPT web" } ?? false)
        XCTAssertNil(preset(PresetGallery.casual.id, in: presets))
        XCTAssertEqual(presets.firstIndex { $0.id == PresetGallery.promptForAI.id }, 3, "Right after Polish email")
    }

    func testChatAppsAddCasualWithMessages() {
        let presets = starters(["net.whatsapp.WhatsApp", "com.apple.MobileSMS"])
        XCTAssertEqual(preset(PresetGallery.casual.id, in: presets)?.apps.filter { !$0.isSite }.map(\.name), ["WhatsApp", "Messages"])
    }

    func testNotionAddsNotionPage() {
        let presets = starters(["notion.id"])
        let notion = preset(PresetGallery.notion.id, in: presets)
        XCTAssertEqual(notion?.apps.filter { !$0.isSite }.map(\.bundleID), ["notion.id"])
        XCTAssertTrue(notion?.apps.contains { $0.siteDomains == ["notion.so", "notion.com"] } ?? false)
        XCTAssertEqual(presets.firstIndex { $0.id == PresetGallery.notion.id }, 3, "Right after Polish email")
        XCTAssertNil(preset(PresetGallery.notion.id, in: starters([])), "Notion web alone adds nothing")
        let page = [notion].compactMap { $0 }
        XCTAssertEqual(Store.pickedFirst(page, bundleID: "com.google.Chrome", site: "www.notion.so", isBrowser: { _ in true }).count, 1)
    }

    /// Five at most: the two open places go to the app presets first, in order, and the rest wait in the gallery.
    func testAFreshInstallStartsWithFive() {
        let apps: Set<String> = ["com.openai.chat", "net.whatsapp.WhatsApp", "notion.id"]
        XCTAssertEqual(starters(apps).map(\.id), [PresetGallery.slack, .proofread, PresetGallery.email, PresetGallery.promptForAI,
                                                  PresetGallery.casual].map(\.id))
        XCTAssertEqual(starters(["notion.id"]).map(\.id), [PresetGallery.slack, .proofread, PresetGallery.email, PresetGallery.notion,
                                                          PresetGallery.shorter].map(\.id))
        let bilingual = PresetGallery.starters(languages: ["he", "en"], installed: { apps.contains($0) })
        XCTAssertEqual(bilingual.map(\.name).suffix(2), ["Translate to English", PresetGallery.promptForAI.name],
                       "translating into the second language comes first")
        for installed: Set<String> in [[], apps] {
            XCTAssertEqual(starters(installed).count, PresetGallery.starterCount)
        }
    }

    /// Every Mac has Messages, so it alone doesn't add a preset to every install.
    func testMessagesAloneAddsNothing() {
        XCTAssertNil(preset(PresetGallery.casual.id, in: starters(["com.apple.MobileSMS"])))
    }

    func testTeamsJoinsTheChatPreset() {
        let chat = preset(PresetGallery.slack.id, in: starters(["com.microsoft.teams2"]))
        XCTAssertEqual(chat?.apps.filter { !$0.isSite }.map(\.bundleID), ["com.tinyspeck.slackmacgap", "com.microsoft.teams2"])
        XCTAssertEqual(chat?.name, "Work chat")
        XCTAssertEqual(preset(PresetGallery.slack.id, in: starters([]))?.name, PresetGallery.slack.name, "Teams web alone keeps the name")
    }

    func testEmailAppsJoinPolishEmail() {
        let mail = preset(PresetGallery.email.id, in: starters(["com.microsoft.Outlook", "com.superhuman.electron"]))
        XCTAssertEqual(mail?.apps.filter { !$0.isSite }.map(\.name), ["Mail", "Outlook", "Superhuman"])
    }

    /// The first preset that lists an app is the one picked there, so no app may be on two starters.
    func testNoAppIsOnTwoStarters() {
        let everything = Set((PresetGallery.teams + PresetGallery.emailApps + PresetGallery.promptForAI.apps
            + PresetGallery.casual.apps + PresetGallery.notion.apps + PresetGallery.slack.apps + PresetGallery.email.apps)
            .filter { !$0.isSite }.map(\.bundleID))
        let ids = starters(everything).flatMap { $0.apps.map(\.bundleID) }
        XCTAssertEqual(ids.count, Set(ids).count)
        XCTAssertTrue(Set(ids.filter { !$0.hasPrefix(AppRef.sitePrefix) }).isSubset(of: everything))
        let domains = starters(everything).flatMap { $0.apps.compactMap(\.siteDomains).joined() }
        XCTAssertEqual(domains.count, Set(domains).count, "No website on two starters")
    }
}

final class StarterOrderTests: XCTestCase {
    /// The first preset is the default for apps without one, so it must write several takes, not proofread.
    func testFirstStarterRewrites() {
        for languages in [["en"], ["en", "he"]] {
            let first = PresetGallery.starters(languages: languages)[0]
            XCTAssertFalse(first.isMinimalEdits)
            XCTAssertGreaterThan(first.takes, 1)
        }
    }

    /// An app installed while Takes runs is noticed once "not installed" is old enough to ask again.
    func testANewlyInstalledAppIsNoticed() {
        let id = "com.example.installed-later-\(UUID().uuidString)"
        let start = Date()
        var installed = false
        var lookUps = 0
        let lookUp: (String) -> Bool = { _ in lookUps += 1; return installed }
        XCTAssertFalse(InstalledApps.contains(id, now: start, lookUp: lookUp))
        installed = true
        XCTAssertFalse(InstalledApps.contains(id, now: start.addingTimeInterval(5), lookUp: lookUp), "kept a while")
        XCTAssertTrue(InstalledApps.contains(id, now: start.addingTimeInterval(InstalledApps.recheckAfter + 1), lookUp: lookUp))
        XCTAssertTrue(InstalledApps.contains(id, now: start.addingTimeInterval(1_000), lookUp: lookUp))
        XCTAssertEqual(lookUps, 2, "installed is kept for good")
    }

    func testSnapshotsDontDependOnThisMac() {
        Store.readOnly = true
        defer { Store.readOnly = false }
        XCTAssertTrue(InstalledApps.contains("com.openai.chat"))
        XCTAssertFalse(InstalledApps.contains("com.apple.Safari"), "only the fixed set, whatever is on this Mac")
    }
}
