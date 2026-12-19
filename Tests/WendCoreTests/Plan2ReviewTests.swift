import Foundation
import Testing
@testable import WendCore

private let chrome = "com.google.Chrome"
private let safari = "com.apple.Safari"

private let manualText = """
    {
      version: 1,
      fallback: "helium",
      unmatched: "helium",
      targets: [
        { id: "acme", browser: "com.google.Chrome", profile: "Profile 2" },
        { id: "helium", browser: "net.imput.helium" },
      ],
      rules: [{ name: "Acme", host: "acme.io", open: "acme" }],
    }
    """

private func manualConfig() throws -> Config { try Config.parse(Data(manualText.utf8)) }

@Suite struct Plan2StoreTests {
    @Test func freshStartWithBrokenSettingsStillRoutesByTheManualFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("wend-p2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = Paths(home: home)
        try FileManager.default.createDirectory(at: paths.config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(manualText.utf8).write(to: paths.config)
        try Data(#"{ version: 1, rules: [{ host: "northwind.io", target: "default" }] }"#.utf8)
            .write(to: ConfigStore.uiURL(next: paths.config))
        let store = ConfigStore(url: paths.config)
        guard case .invalid(_, let lastGood?) = store.reload() else { Issue.record("no last good"); return }
        #expect(lastGood.rules.map(\.name) == ["Acme"])
        let active = store.active(previousBrowser: nil)
        #expect(active.fallback == "helium")
        #expect(active.rules.map(\.name) == ["Acme"])
    }
}

@Suite struct Plan2MergeTests {
    @Test func fallbackChosenInSettingsMovesUnmatchedLinksThatUsedTheFallback() throws {
        let merged = try manualConfig().merging(UISettings(fallback: "acme"))
        #expect(merged.fallback == "acme")
        #expect(merged.unmatched == .target("acme"))
    }

    @Test func unmatchedTargetOtherThanTheFallbackStays() throws {
        var manual = try manualConfig()
        manual.unmatched = .target("acme")
        #expect(try manual.merging(UISettings(fallback: "helium")).unmatched == .target("acme"))
        manual.unmatched = .ask
        #expect(try manual.merging(UISettings(fallback: "acme")).unmatched == .ask)
    }

    @Test func testerNamesTheUnmatchedTarget() throws {
        var manual = try manualConfig()
        manual.unmatched = .target("acme")
        let environment = RoutingEnvironment(slackTeams: [:], profiles: [:])
        let answer = LinkTestAnswer(text: "https://kate.io", source: nil, config: manual, environment: environment, manualCount: 1)
        #expect(answer.detail == "No matching rule · Opens in Acme")
        manual.unmatched = .target("helium")
        #expect(LinkTestAnswer(text: "https://kate.io", source: nil, config: manual, environment: environment, manualCount: 1)
            .detail == "No matching rule · Use fallback")
    }

    @Test func typedFolderEscapesAreUppercased() throws {
        #expect(try RuleInput.folder("/caf%c3%a9") == "/caf%C3%A9")
    }
}

@Suite struct Plan2PersistTests {
    let shown = UISettings(profiles: [
        UIProfile(id: "acme", name: "Acme", bundleID: chrome, directory: "Profile 2"),
        UIProfile(id: "ui-com.google.Chrome", name: "Chrome", bundleID: chrome),
        UIProfile(id: "ui-com.apple.Safari", name: "Safari", bundleID: safari),
    ], fallback: "ui-com.apple.Safari")

    @Test func untouchedDiscoveryAndComputedFallbackAreNotWritten() throws {
        var value = shown
        value.tracking = false
        let written = Setup.persisted(value, shown: shown, saved: UISettings(), manual: try manualConfig())
        #expect(written == UISettings(tracking: false))
    }

    @Test func profilesARuleOrFallbackNeedsAreWritten() throws {
        var value = shown
        value.rules = [UIRule(host: "kate.io", target: "ui-com.google.Chrome"), UIRule(host: "acme.io", target: "acme")]
        let written = Setup.persisted(value, shown: shown, saved: UISettings(), manual: try manualConfig())
        #expect(written.profiles.map { $0.id } == ["ui-com.google.Chrome"])
        #expect(written.fallback == nil)
        _ = try manualConfig().merging(written)

        value.fallback = "ui-com.google.Chrome"
        value.rules = []
        let chosen = Setup.persisted(value, shown: shown, saved: UISettings(), manual: try manualConfig())
        #expect(chosen.fallback == "ui-com.google.Chrome")
        #expect(chosen.profiles.map { $0.id } == ["ui-com.google.Chrome"])
    }

    @Test func editedAndSavedProfilesAreKept() throws {
        var value = shown
        value.profiles[2].visible = false
        let saved = UISettings(profiles: [shown.profiles[0]], fallback: "ui-com.apple.Safari")
        let written = Setup.persisted(value, shown: shown, saved: saved, manual: try manualConfig())
        #expect(written.profiles.map { $0.id } == ["acme", "ui-com.apple.Safari"])
        #expect(written.fallback == "ui-com.apple.Safari")
    }

    @Test func profileAddedByThePickerIsWrittenWithoutTheRest() throws {
        var value = shown
        value.profiles.append(UIProfile(id: "ui-org.mozilla.firefox", name: "Firefox", bundleID: "org.mozilla.firefox"))
        let written = Setup.persisted(value, shown: shown, saved: UISettings(), manual: try manualConfig())
        #expect(written.profiles.map { $0.id } == ["ui-org.mozilla.firefox"])
    }

    @Test func reorderWritesTheWholeList() throws {
        var value = shown
        value.profiles.swapAt(0, 2)
        let written = Setup.persisted(value, shown: shown, saved: UISettings(), manual: try manualConfig())
        #expect(written.profiles == value.profiles)
    }
}

@Suite struct Plan2RememberTests {
    let kate = UIProfile(id: "ui-com.google.Chrome", name: "Chrome", bundleID: chrome)

    @Test func newRuleReplacesTheSameConditionsAndAddsItsProfile() {
        let settings = UISettings(rules: [UIRule(host: "kate.io", target: "old"), UIRule(host: "acme.io", target: "old")])
        let result = settings.remembering(UIRule(host: "kate.io", target: kate.id), profile: kate, isTarget: false)
        #expect(result?.rules == [UIRule(host: "kate.io", target: kate.id), UIRule(host: "acme.io", target: "old")])
        #expect(result?.profiles == [kate])
    }

    @Test func manualTargetIsNotCopiedIntoProfiles() {
        let acme = UIProfile(id: "acme", name: "Acme", bundleID: chrome, directory: "Profile 2")
        let result = UISettings().remembering(UIRule(host: "kate.io", target: "acme"), profile: acme, isTarget: true)
        #expect(result?.profiles == [])
    }

    @Test func hostRuleGoesBelowTheMoreSpecificRulesOfThatHost() {
        let settings = UISettings(profiles: [kate], rules: [
            UIRule(host: "acme.io", target: kate.id),
            UIRule(host: "github.com", target: kate.id, folder: "/acme"),
            UIRule(host: "github.com", target: kate.id, source: "com.example.chat"),
            UIRule(host: "kate.io", target: kate.id),
        ])
        let result = settings.remembering(UIRule(host: "github.com", target: kate.id), profile: kate, isTarget: false)
        #expect(result?.rules.map { $0.host + ($0.folder ?? "") + ($0.source ?? "") }
            == ["acme.io", "github.com/acme", "github.comcom.example.chat", "github.com", "kate.io"])
        let folder = settings.remembering(UIRule(host: "github.com", target: kate.id, folder: "/kate"), profile: kate, isTarget: false)
        #expect(folder?.rules.first == UIRule(host: "github.com", target: kate.id, folder: "/kate"))
    }

    @Test func profileThatNowMeansAnotherBrowserIsRefused() {
        let settings = UISettings(profiles: [UIProfile(id: kate.id, name: "Chrome", bundleID: safari)])
        #expect(settings.remembering(UIRule(host: "kate.io", target: kate.id), profile: kate, isTarget: false) == nil)
    }
}

@Suite struct Plan2PickerTests {
    @Test func noRuleFromThePickerWhenTheManualFileAlreadyDecidesTheLink() throws {
        var config = try manualConfig()
        config.rules = [Rule(name: "Kate", host: ["kate.io"], open: .ask)]
        config = try config.merging(UISettings(rules: [UIRule(host: "northwind.io", target: "acme")]))
        func picker(_ text: String) -> PickerState {
            guard case .ask(let pending) = decide(text, LinkContext(option: true), config, RoutingEnvironment(slackTeams: [:], profiles: [:])) else {
                fatalError("expected the picker")
            }
            return PickerState(pending, config: config, discovery: DiscoveryReport(), appNames: [:])
        }
        var blocked = picker("https://kate.io/a")
        let began = blocked.beginRule()
        #expect(began)
        #expect(blocked.ruleDraft?.scopes == [])
        #expect(blocked.ruleDraft?.error == "wend.json5 already has a rule for this link. Change it there.")
        blocked.moveScope(1)
        #expect(blocked.ruleDraft?.error != nil)
        let step = blocked.chooseScope()
        #expect(step == nil)
        blocked.back()
        #expect(blocked.ruleDraft == nil)

        // A link that waited through a reload is judged by the config its rows came from.
        var reloaded = try manualConfig()
        reloaded.rules = [Rule(name: "Other", host: ["acme.io"], open: .ask), Rule(name: "Kate", host: ["kate.io"], open: .ask)]
        var waited = PickerState(blocked.pending, config: reloaded, discovery: DiscoveryReport(), appNames: [:])
        _ = waited.beginRule()
        #expect(waited.ruleDraft?.scopes == [])

        var free = picker("https://northwind.io/a")
        let freeBegan = free.beginRule()
        #expect(freeBegan)
        #expect(free.ruleDraft?.error == nil)
        #expect(free.ruleDraft?.scopes.isEmpty == false)
    }
}
