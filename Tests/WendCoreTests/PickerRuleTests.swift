import Foundation
import Testing
@testable import WendCore

private let chrome = "com.google.Chrome"
private let safari = "com.apple.Safari"
private let firefox = "org.mozilla.firefox"
private let slackApp = "com.tinyspeck.slackmacgap"

private let base = Config(
    fallback: "personal",
    targets: [
        Target(id: "acme", kind: .browser(bundleID: chrome, profile: "Profile 2")),
        Target(id: "personal", kind: .browser(bundleID: chrome, profile: "Default")),
        Target(id: "northwind", kind: .browser(bundleID: chrome, profile: "Profile 3")),
        Target(id: "slack", kind: .app(bundleID: slackApp, rewrite: .slack)),
    ],
    rules: [Rule(name: "Acme", host: ["*.acme.io"], open: .target("acme"))])

private let discovery = DiscoveryReport(browsers: [
    InstalledBrowser(bundleID: chrome, name: "Google Chrome", profiles: [
        BrowserProfile(directory: "Default", name: "Kate", color: 0xFF1A73E8),
        BrowserProfile(directory: "Profile 2", name: "Acme", color: 0xFFD93025),
    ]),
    InstalledBrowser(bundleID: safari, name: "Safari", profiles: nil),
    InstalledBrowser(bundleID: firefox, name: "Firefox", profiles: nil),
])

private func link(_ text: String, source: Source? = Source(bundleID: slackApp, confidence: .high),
                  config: Config = base) -> PendingLink {
    let context = LinkContext(source: source, option: true)
    guard case .ask(let pending) = decide(text, context, config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else {
        fatalError("expected the picker for \(text)")
    }
    return pending
}

private func state(_ text: String = "https://github.com/acme/design?tab=1#readme",
                   source: Source? = Source(bundleID: slackApp, confidence: .high),
                   profiles: [UIProfile] = [], rules: [UIRule] = []) -> PickerState {
    var config = base
    config.uiSettings = UISettings(profiles: profiles, rules: rules)
    return PickerState(link(text, source: source, config: config), config: config, discovery: discovery, appNames: [:])
}

private func actions(_ rows: [PickerRow]) -> [PickerRow.Action] { rows.map(\.action) }

@Suite struct PickerPresentationTests {
    @Test func skippedSetupSavesTheBrowserInsteadOfDefault() throws {
        let config = Config.withoutFile(previousBrowser: chrome)
        let picker = PickerState(link("https://example.com", config: config), config: config, discovery: discovery, appNames: [:])
        let row = try #require(picker.rows.first)
        let saved = try #require(picker.savedRule(for: row, scope: .host))
        #expect(saved.rule.target != "default")
        #expect(saved.profile.name == "Google Chrome")
        let ui = try #require(UISettings().remembering(saved.rule, profile: saved.profile,
                                                        isTarget: config.target(saved.rule.target) != nil))
        for next in [Config.withoutFile(previousBrowser: firefox), base] {
            let merged = try next.merging(ui)
            #expect(merged.target(saved.rule.target)?.bundleID == chrome)
        }
    }

    @Test func renamingThePreviousBrowserDoesNotAddASecondRow() throws {
        let ui = UISettings(profiles: [UIProfile(id: "safari", name: "Personal", bundleID: safari)])
        let config = try Config.withoutFile(previousBrowser: safari).merging(ui)
        let picker = PickerState(link("https://example.com", config: config), config: config, discovery: discovery, appNames: [:])
        #expect(picker.rows.filter { $0.bundleID == safari }.map(\.name) == ["Personal"])
        #expect(config.fallbackTarget?.bundleID == safari)
    }

    @Test func setupReplacesOnlyTheSyntheticDefault() throws {
        let ui = UISettings(profiles: [UIProfile(id: "safari", name: "Safari", bundleID: safari)], fallback: "safari")
        let automatic = Config.withoutFile(previousBrowser: safari)
        let manual = Config(fallback: "default", targets: automatic.targets)
        for (base, expected) in [(automatic, ["safari"]), (manual, ["safari", "default"])] {
            let config = try base.merging(ui)
            let picker = PickerState(link("https://example.com", config: config), config: config, discovery: discovery, appNames: [:])
            #expect(actions(picker.rows.filter { $0.bundleID == safari }) == expected.map(PickerRow.Action.target))
        }
    }

    @Test func noUISettingsKeepsTheOrder() {
        #expect(actions(state().rows) == [
            .target("personal"), .target("acme"), .target("northwind"), .target("slack"),
            .browser(chrome), .browser(safari), .browser(firefox),
        ])
    }

    @Test func profileOrderSortsTheRestButNotTheSuggestions() {
        let rows = state("https://jira.acme.io/x", profiles: [
            UIProfile(id: "northwind", name: "Northwind", bundleID: chrome, directory: "Profile 3"),
            UIProfile(id: "ui-\(firefox)", name: "Firefox", bundleID: firefox),
            UIProfile(id: "acme", name: "Acme", bundleID: chrome, directory: "Profile 2"),
        ]).rows
        #expect(actions(rows) == [
            .target("acme"), .target("personal"),
            .target("northwind"), .browser(firefox), .target("slack"), .browser(chrome), .browser(safari),
        ])
        #expect(rows.map(\.endsGroup) == [false, true, false, false, false, false, false])
    }

    @Test func renameAndColourOverrideTheRow() {
        let rows = state(profiles: [
            UIProfile(id: "acme", name: "Acme work", bundleID: chrome, directory: "Profile 2", color: 0xFF26A678),
            UIProfile(id: "ui-\(safari)", name: "Reading", bundleID: safari, color: 0xFF3478EF),
        ]).rows
        let acme = rows.first { $0.action == .target("acme") }
        #expect(acme?.name == "Acme work")
        #expect(acme?.color == 0xFF26A678)
        #expect(acme?.detail == "Google Chrome · Profile 2")
        let reading = rows.first { $0.action == .browser(safari) }
        #expect(reading?.name == "Reading")
        #expect(reading?.color == 0xFF3478EF)
    }

    @Test func blankRenameKeepsTheName() {
        let rows = state(profiles: [UIProfile(id: "acme", name: "  ", bundleID: chrome, directory: "Profile 2")]).rows
        #expect(rows.first { $0.action == .target("acme") }?.name == "Acme")
    }

    @Test func hiddenProfilesStayHiddenEvenWhenARuleMatches() {
        let rows = state("https://jira.acme.io/x", profiles: [
            UIProfile(id: "acme", name: "Acme", bundleID: chrome, directory: "Profile 2", visible: false),
            UIProfile(id: "northwind", name: "Northwind", bundleID: chrome, directory: "Profile 3", visible: false),
            UIProfile(id: "ui-\(safari)", name: "Safari", bundleID: safari, visible: false),
        ]).rows
        #expect(actions(rows) == [.target("personal"), .target("slack"), .browser(chrome), .browser(firefox)])
    }

    @Test func hiddenFallbackIsLeftOutWithoutAMatch() {
        let rows = state(profiles: [UIProfile(id: "personal", name: "Personal", bundleID: chrome, directory: "Default", visible: false)]).rows
        #expect(!actions(rows).contains(.target("personal")))
        #expect(rows.first?.endsGroup == false)
    }

    @Test func everythingHiddenStillLeavesAChoice() {
        let ids = ["acme", "personal", "northwind", "slack"]
        let profiles = ids.map { UIProfile(id: $0, name: $0, bundleID: chrome, visible: false) }
            + [chrome, safari, firefox].map { UIProfile(id: "ui-\($0)", name: $0, bundleID: $0, visible: false) }
        let rows = state(profiles: profiles).rows
        #expect(rows.count == 7)
    }
}

@Suite struct PickerRuleScopeTests {
    @Test func folderHostAndSourceForAKnownSource() {
        let picker = state()
        #expect(picker.ruleScopes(for: picker.rows[0]) == [.folder("/acme"), .host, .source(slackApp)])
    }

    @Test func noFolderAtTheRootAndNoSourceWhenUnknownOrUnsure() {
        #expect(state("https://github.com/").ruleScopes(for: state().rows[0]) == [.host, .source(slackApp)])
        let unsure = state(source: Source(bundleID: slackApp, confidence: .low))
        #expect(unsure.ruleScopes(for: unsure.rows[0]) == [.folder("/acme"), .host])
        let unknown = state(source: nil)
        #expect(unknown.ruleScopes(for: unknown.rows[0]) == [.folder("/acme"), .host])
    }

    @Test func folderNeverCarriesWildcardsOrDotSegments() {
        #expect(!state("https://github.com/a*b/c").ruleScopes(for: state().rows[0]).contains { if case .folder = $0 { true } else { false } })
        #expect(state("https://github.com/acme").ruleScopes(for: state().rows[0]).first == .folder("/acme"))
        #expect(state("https://github.com/acme/").ruleScopes(for: state().rows[0]).first == .folder("/acme"))
        #expect(state("https://github.com//x").ruleScopes(for: state().rows[0]).first == .host)
    }

    @Test func noRuleForCopyOrAnInvalidLink() {
        let invalid = state("https://acme.io/q?a b")
        #expect(invalid.ruleScopes(for: invalid.rows[0]).isEmpty)
        var copy = state()
        let began = copy.beginRule(PickerRow(action: .copy, name: "Copy link"))
        #expect(!began)
        #expect(copy.ruleDraft == nil)
    }

    @Test func hostRuleForATargetUsesItsID() {
        let picker = state()
        let saved = picker.savedRule(for: picker.rows[1], scope: .host)
        #expect(saved?.rule == UIRule(host: "github.com", target: "acme"))
        #expect(saved?.profile == UIProfile(id: "acme", name: "Acme", bundleID: chrome, directory: "Profile 2"))
    }

    @Test func existingProfileIsReused() {
        let acme = UIProfile(id: "acme", name: "Acme work", bundleID: chrome, directory: "Profile 2", color: 0xFF26A678)
        let picker = state(profiles: [acme])
        let row = picker.rows.first { $0.action == .target("acme") }!
        #expect(picker.savedRule(for: row, scope: .host)?.profile == acme)
    }

    @Test func sourceAndFolderRulesNeverCarryTheQueryOrFragment() {
        let picker = state()
        #expect(picker.savedRule(for: picker.rows[0], scope: .source(slackApp))?.rule
            == UIRule(host: "github.com", target: "personal", source: slackApp))
        #expect(picker.savedRule(for: picker.rows[0], scope: .folder("/acme"))?.rule
            == UIRule(host: "github.com", target: "personal", folder: "/acme"))
    }

    @Test func scopesOutsideTheOfferAreRefused() {
        let picker = state()
        #expect(picker.savedRule(for: picker.rows[0], scope: .folder("/other")) == nil)
        #expect(picker.savedRule(for: picker.rows[0], scope: .source("com.apple.iCal")) == nil)
    }

    @Test func discoveredBrowserGetsAStableUIID() {
        let picker = state()
        let row = picker.rows.first { $0.action == .browser(safari) }!
        let saved = picker.savedRule(for: row, scope: .host)
        #expect(saved?.rule == UIRule(host: "github.com", target: "ui-\(safari)"))
        #expect(saved?.profile == UIProfile(id: "ui-\(safari)", name: "Safari", bundleID: safari))
    }

    @Test func discoveredBrowserIDAvoidsCollisions() {
        var config = base
        config.targets.append(Target(id: "ui-\(safari)", kind: .app(bundleID: slackApp, rewrite: nil)))
        config.uiSettings = UISettings(profiles: [UIProfile(id: "ui-\(safari)-2", name: "Other", bundleID: chrome, directory: "Default")])
        let picker = PickerState(link("https://github.com/acme", config: config), config: config, discovery: discovery, appNames: [:])
        let row = picker.rows.first { $0.action == .browser(safari) }!
        #expect(picker.savedRule(for: row, scope: .host)?.profile.id == "ui-\(safari)-3")
    }

    @Test func discoveredBrowserReusesItsProfile() {
        let reading = UIProfile(id: "ui-\(safari)", name: "Reading", bundleID: safari, color: 0xFF3478EF)
        let picker = state(profiles: [reading])
        let row = picker.rows.first { $0.action == .browser(safari) }!
        #expect(picker.savedRule(for: row, scope: .host)?.profile == reading)
    }
}

@Suite struct PickerRuleFlowTests {
    @Test func hostScopeSavesAtOnce() {
        var picker = state()
        let began = picker.beginRule()
        #expect(began)
        #expect(picker.ruleDraft?.row == picker.rows[0])
        picker.moveScope(1)
        let step = picker.chooseScope()
        #expect(step == .save(UIRule(host: "github.com", target: "personal"), picker.savedRule(for: picker.rows[0], scope: .host)!.profile))
    }

    @Test func folderNeedsAConfirmation() {
        var picker = state()
        let began = picker.beginRule(picker.rows[1])
        #expect(began)
        let first = picker.chooseScope(0)
        #expect(first == .confirm("/acme"))
        #expect(picker.ruleDraft?.confirming == "/acme")
        let second = picker.chooseScope()
        #expect(second == .save(UIRule(host: "github.com", target: "acme", folder: "/acme"),
                                              picker.savedRule(for: picker.rows[1], scope: .host)!.profile))
    }

    @Test func backLeavesTheConfirmationThenTheDraft() {
        var picker = state()
        picker.beginRule()
        _ = picker.chooseScope(0)
        picker.back()
        #expect(picker.ruleDraft != nil)
        #expect(picker.ruleDraft?.confirming == nil)
        picker.back()
        #expect(picker.ruleDraft == nil)
    }

    @Test func movingAwayFromTheFolderDropsItsConfirmation() {
        var picker = state()
        picker.beginRule()
        _ = picker.chooseScope(0)
        picker.selectScope(1)
        #expect(picker.ruleDraft?.confirming == nil)
        let step = picker.chooseScope()
        #expect(step == .save(UIRule(host: "github.com", target: "personal"),
                                              picker.savedRule(for: picker.rows[0], scope: .host)!.profile))
    }

    @Test func scopeSelectionClampsAndOutOfRangeChoosesNothing() {
        var picker = state()
        picker.beginRule()
        picker.moveScope(-5)
        #expect(picker.ruleDraft?.selection == 0)
        picker.moveScope(50)
        #expect(picker.ruleDraft?.selection == 2)
        let none = picker.chooseScope(7)
        #expect(none == nil)
    }

    @Test func failedSaveIsShownAndClearedOnTheNextStep() {
        var picker = state()
        picker.beginRule()
        picker.saveFailed()
        #expect(picker.ruleDraft?.error == "Wend could not save the rule. Nothing was opened.")
        picker.moveScope(1)
        #expect(picker.ruleDraft?.error == nil)
    }

    @Test func rowAndPageKeysAreIdleWhileSaving() {
        var config = base
        for index in 0..<12 { config.targets.append(Target(id: "extra-\(index)", kind: .browser(bundleID: "com.example.b\(index)", profile: nil))) }
        var picker = PickerState(link("https://github.com/acme", config: config), config: config, discovery: discovery, appNames: [:])
        picker.movePage(1)
        picker.select(2)
        let before = picker
        picker.beginRule()
        picker.moveSelection(1)
        picker.movePage(-1)
        #expect(picker.page == 1)
        #expect(picker.selection == 2)
        picker.back()
        #expect(picker == before)
    }

    @Test func hoverSelectsAVisibleRow() {
        var picker = state()
        picker.select(2)
        #expect(picker.selection == 2)
        picker.select(40)
        #expect(picker.selection == 2)
    }
}
