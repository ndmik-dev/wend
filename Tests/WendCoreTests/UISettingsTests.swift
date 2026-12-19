import Foundation
import Testing
@testable import WendCore

private let manual = """
    {
      version: 1,
      fallback: "helium",
      targets: [
        { id: "acme", browser: "com.google.Chrome", profile: "Profile 2" },
        { id: "helium", browser: "net.imput.helium" },
        { id: "slack", app: "com.tinyspeck.slackmacgap", rewrite: "slack", else: "helium" },
      ],
      rules: [{ name: "Acme", host: "acme.io", open: "acme" }],
    }
    """

private func temporaryPaths() throws -> Paths {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("wend-ui-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return Paths(home: home)
}

private func put(_ text: String, _ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func uiURL(_ paths: Paths) -> URL { ConfigStore.uiURL(next: paths.config) }

private func link(_ text: String) throws -> Link { try Link.parse(text).get() }

private func mergeErrors(_ ui: UISettings, _ base: Config? = nil) -> [String] {
    do {
        _ = try (base ?? Config.parse(Data(manual.utf8))).merging(ui)
        return []
    } catch {
        return (error as? ConfigError)?.messages ?? ["\(error)"]
    }
}

private let kate = UIProfile(id: "kate", name: "Kate", bundleID: "com.google.Chrome", directory: "Default", color: 0xFF3366CC)

@Suite struct UIRuleTests {
    @Test func hostOnly() {
        let rule = UIRule(host: "github.com", target: "acme").rule
        #expect(rule == Rule(name: "github.com", host: ["github.com"], open: .target("acme")))
    }

    @Test func folderMatchesOnSegmentBoundaries() throws {
        let rule = UIRule(host: "github.com", target: "acme", folder: "/acme-inc/").rule
        #expect(rule.path == ["/acme-inc/**"])
        #expect(rule.name == "github.com/acme-inc")
        #expect(rule.matches(try link("https://github.com/acme-inc"), LinkContext()))
        #expect(rule.matches(try link("https://github.com/acme-inc/repo?tab=1"), LinkContext()))
        #expect(!rule.matches(try link("https://github.com/acme-incx"), LinkContext()))
        #expect(!rule.matches(try link("https://gitlab.com/acme-inc"), LinkContext()))
    }

    @Test func rootFolderIsNoFolder() {
        #expect(UIRule(host: "a.io", target: "acme", folder: "/").rule.path == nil)
    }

    @Test func sourceNeedsHighConfidence() throws {
        let rule = UIRule(host: "acme.io", target: "acme", source: "com.tinyspeck.slackmacgap").rule
        #expect(rule.from == ["com.tinyspeck.slackmacgap"])
        #expect(rule.sourceConfidence == .high)
        #expect(rule.name == "acme.io from com.tinyspeck.slackmacgap")
        #expect(rule.matches(try link("https://acme.io"), LinkContext(source: Source(bundleID: "com.tinyspeck.slackmacgap", confidence: .high))))
        #expect(!rule.matches(try link("https://acme.io"), LinkContext()))
    }

    @Test func askTarget() {
        #expect(UIRule(host: "meet.google.com", target: "ask").rule.open == .ask)
    }
}

@Suite struct UIMergeTests {
    private let base: Config = try! Config.parse(Data(manual.utf8))

    @Test func emptySettingsChangeNothing() throws {
        #expect(try base.merging(UISettings()) == base)
    }

    @Test func manualRulesFirst() throws {
        let merged = try base.merging(UISettings(rules: [UIRule(host: "acme.io", target: "helium")]))
        #expect(merged.rules.map(\.name) == ["Acme", "acme.io"])
        #expect(evaluate(try link("https://acme.io"), LinkContext(), merged).decision == .target("acme"))
        #expect(merged.uiSettings.rules.count == 1)
    }

    @Test func newProfileAddsBrowserTargetAndKnownIdOnlyPresents() throws {
        let shown = UIProfile(id: "acme", name: "Acme work", bundleID: "com.google.Chrome", color: 0xFF00AA00, visible: false)
        let merged = try base.merging(UISettings(profiles: [shown, kate], rules: [UIRule(host: "kate.io", target: "kate")]))
        #expect(merged.targets.map(\.id) == ["acme", "helium", "slack", "kate"])
        #expect(merged.target("kate")?.kind == .browser(bundleID: "com.google.Chrome", profile: "Default"))
        #expect(merged.target("acme") == base.target("acme"))
        #expect(merged.uiSettings.profiles == [shown, kate])
    }

    @Test func chromiumBundleIdIsCanonical() throws {
        let merged = try base.merging(UISettings(profiles: [UIProfile(id: "x", name: "X", bundleID: "COM.google.chrome", directory: "Default")]))
        #expect(merged.target("x")?.bundleID == "com.google.Chrome")
    }

    @Test func scalarsOverride() throws {
        let merged = try base.merging(UISettings(profiles: [kate], fallback: "kate", ask: false, tracking: false))
        #expect(merged.fallback == "kate")
        #expect(merged.unmatched == .target("kate"))
        #expect(!merged.clean.tracking)
        let asking = try base.merging(UISettings(ask: true))
        #expect(asking.unmatched == .ask)
        #expect(asking.fallback == "helium")
    }

    @Test func invalidSettingsAreReportedByPlace() {
        let errors = mergeErrors(UISettings(
            profiles: [
                UIProfile(id: "", name: "", bundleID: "a.b"),
                UIProfile(id: "ask", name: "Ask", bundleID: "a.b"),
                UIProfile(id: "w", name: "Wend", bundleID: "dev.ndmik.wend"),
                UIProfile(id: "s", name: "Safari", bundleID: "com.apple.Safari", directory: "Default"),
                UIProfile(id: "c", name: "C", bundleID: "com.google.Chrome", directory: "../x"),
                UIProfile(id: "e", name: "E", bundleID: ""),
                UIProfile(id: "k", name: "K", bundleID: "a.b", color: -1),
                UIProfile(id: "k", name: "K", bundleID: "a.b"),
            ],
            rules: [
                UIRule(host: "a.io/x", target: "acme"),
                UIRule(host: "a.io", target: "nobody"),
                UIRule(host: "a.io", target: "acme", folder: "acme"),
                UIRule(host: "a.io", target: "acme", folder: "/a*"),
                UIRule(host: "a.io", target: "acme", folder: "/a?b=1"),
                UIRule(host: "a.io", target: "acme", folder: "/a#b"),
                UIRule(host: "a.io", target: "acme", folder: "/a/../b"),
                UIRule(host: "a.io", target: "acme", folder: "/a b"),
                UIRule(host: "a.io", target: "acme", folder: "/a%zz"),
                UIRule(host: "a.io", target: "acme", source: " "),
            ],
            fallback: "slack"))
        #expect(errors == [
            "rules.ui.json5 profiles[0]: id is empty",
            "rules.ui.json5 profiles[1]: \"ask\" is reserved",
            "rules.ui.json5 profiles[2]: \"dev.ndmik.wend\" is Wend itself",
            "rules.ui.json5 profiles[3]: \"directory\" works with Chrome and Helium only",
            "rules.ui.json5 profiles[4]: directory must be a directory name",
            "rules.ui.json5 profiles[5]: bundle id is empty",
            "rules.ui.json5 profiles[6]: color must be ARGB from 0 to 0xFFFFFFFF",
            "rules.ui.json5 profiles[7]: duplicate id",
            "rules.ui.json5 rules[0]: \"a.io/x\" is not a host or *.host pattern",
            "rules.ui.json5 rules[1]: target \"nobody\" is not a target",
            "rules.ui.json5 rules[2]: folder \"acme\" must start with \"/\"",
            "rules.ui.json5 rules[3]: folder \"/a*\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[4]: folder \"/a?b=1\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[5]: folder \"/a#b\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[6]: folder \"/a/../b\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[7]: folder \"/a b\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[8]: folder \"/a%zz\" must be a plain percent-encoded path",
            "rules.ui.json5 rules[9]: source is not a bundle id",
            "rules.ui.json5 fallback: \"slack\" is not a browser target",
        ])
    }

    @Test func unknownFallback() {
        #expect(mergeErrors(UISettings(fallback: "nobody")) == ["rules.ui.json5 fallback: \"nobody\" is not a target"])
    }

    @Test func logLineHidesValues() {
        let error = ConfigError(mergeErrors(UISettings(rules: [UIRule(host: "secret.acme.io/x", target: "acme")])))
        #expect(error.logLine == "config error: rules.ui.json5 rules[0]")
    }

    @Test func profileForManualTargetSkipsTargetChecks() throws {
        let shown = UIProfile(id: "slack", name: "Slack", bundleID: "com.tinyspeck.slackmacgap", directory: "Default")
        #expect(mergeErrors(UISettings(profiles: [shown])) == [])
    }
}

@Suite struct UIFileTests {
    @Test func roundTrip() throws {
        let settings = UISettings(profiles: [kate, UIProfile(id: "h", name: "Helium", bundleID: "net.imput.helium", visible: false)],
                                  rules: [UIRule(host: "github.com", target: "kate", folder: "/acme-inc", source: "com.tinyspeck.slackmacgap"),
                                          UIRule(host: "*.acme.io", target: "ask")],
                                  fallback: "kate", ask: false, tracking: true)
        #expect(try UISettings.parse(settings.encoded()) == settings)
        #expect(try UISettings.parse(UISettings().encoded()) == UISettings())
    }

    @Test func handEditedJSON5() throws {
        let settings = try UISettings.parse(Data("""
            // edited
            { version: 1, rules: [{ host: "acme.io", target: "acme", }], }
            """.utf8))
        #expect(settings == UISettings(rules: [UIRule(host: "acme.io", target: "acme")]))
    }

    @Test func unknownKeysAndSyntax() {
        func errors(_ text: String) -> [String] {
            do { _ = try UISettings.parse(Data(text.utf8)); return [] } catch { return error.messages }
        }
        #expect(errors(#"{ version: 1, rules: [{ host: "a.io", target: "x", hots: "b" }] }"#)
                == ["rules.ui.json5 rules[0]: unknown key \"hots\""])
        #expect(errors(#"{ version: 2 }"#) == ["rules.ui.json5 version: expected 1, found 2"])
        #expect(errors("{ version: 1,").first?.hasPrefix("rules.ui.json5 syntax:") == true)
    }
}

@Suite struct UIStoreTests {
    @Test func existingInstallIsUnchanged() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        let store = ConfigStore(url: paths.config)
        guard case .loaded(let config) = store.reload() else { Issue.record("not loaded"); return }
        #expect(config == (try Config.parse(Data(manual.utf8))))
        #expect(store.manualConfig == config)
        #expect(store.uiSettings == UISettings())
        #expect(store.uiURL == paths.config.deletingLastPathComponent().appendingPathComponent("rules.ui.json5"))
    }

    @Test func sidecarIsMerged() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        try put(#"{ version: 1, rules: [{ host: "acme.io", target: "helium" }, { host: "helium.io", target: "helium" }] }"#, uiURL(paths))
        let store = ConfigStore(url: paths.config)
        store.reload()
        let config = store.active(previousBrowser: nil)
        #expect(config.rules.map(\.name) == ["Acme", "acme.io", "helium.io"])
        #expect(store.manualConfig?.rules.count == 1)
        #expect(store.uiSettings.rules.count == 2)
        #expect(store.error == nil)
    }

    @Test func settingsOnly() throws {
        let paths = try temporaryPaths()
        let ui = UISettings(profiles: [kate], rules: [UIRule(host: "kate.io", target: "kate")])
        try put(String(decoding: ui.encoded(), as: UTF8.self), uiURL(paths))
        let store = ConfigStore(url: paths.config)
        #expect(store.reload() != .missing)
        #expect(store.manualConfig == nil)
        #expect(store.uiSettings == ui)
        let config = store.active(previousBrowser: "net.imput.helium")
        #expect(config.fallbackTarget?.bundleID == "net.imput.helium")
        #expect(config.unmatched == .ask)
        #expect(evaluate(try link("https://kate.io"), LinkContext(), config).decision == .target("kate"))
    }

    @Test func settingsOnlyWithFallback() throws {
        let paths = try temporaryPaths()
        let store = ConfigStore(url: paths.config)
        store.reload()
        try store.saveUI(UISettings(profiles: [kate], fallback: "kate", ask: false), replacing: UISettings())
        let config = store.active(previousBrowser: "net.imput.helium")
        #expect(config.fallback == "kate")
        #expect(config.unmatched == .target("kate"))
    }

    @Test func invalidSidecarKeepsLastGoodAndManualStillReloads() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        try put(#"{ version: 1, rules: [{ host: "kate.io", target: "helium" }] }"#, uiURL(paths))
        let store = ConfigStore(url: paths.config)
        store.reload()
        try put(#"{ version: 1, rules: [{ host: "kate.io", target: "nobody" }] }"#, uiURL(paths))
        guard case .invalid(let error, let lastGood?)? = store.reloadIfChanged() else { Issue.record("not invalid"); return }
        #expect(error.messages == ["rules.ui.json5 rules[0]: target \"nobody\" is not a target"])
        #expect(lastGood.rules.map(\.name) == ["Acme", "kate.io"])
        // Settings shows what is on disk, so the owner can fix it there.
        #expect(store.uiSettings.rules == [UIRule(host: "kate.io", target: "nobody")])
        try put(manual.replacingOccurrences(of: "name: \"Acme\"", with: "name: \"Acme 2\""), paths.config)
        _ = store.reloadIfChanged()
        #expect(store.active(previousBrowser: nil).rules.map(\.name) == ["Acme 2", "kate.io"])
        #expect(store.error == error)
        try store.saveUI(UISettings(rules: [UIRule(host: "kate.io", target: "acme")]), replacing: store.uiSettings)
        #expect(store.error == nil)
        #expect(evaluate(try link("https://kate.io"), LinkContext(), store.active(previousBrowser: nil)).decision == .target("acme"))
    }

    @Test func manualEditThatBreaksSettingsKeepsBoth() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        try put(#"{ version: 1, rules: [{ host: "kate.io", target: "acme" }] }"#, uiURL(paths))
        let store = ConfigStore(url: paths.config)
        store.reload()
        try put(manual.replacingOccurrences(of: "\"acme\"", with: "\"northwind\""), paths.config)
        guard case .invalid(let error, _)? = store.reloadIfChanged() else { Issue.record("not invalid"); return }
        #expect(error.messages == ["rules.ui.json5 rules[0]: target \"acme\" is not a target"])
        #expect(store.active(previousBrowser: nil).target("acme") != nil)
    }

    @Test func invalidManualStillReportsAndKeepsLastGood() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        let store = ConfigStore(url: paths.config)
        store.reload()
        try put("{", paths.config)
        try put(#"{ version: 1, rules: [{ host: "kate.io", target: "helium" }] }"#, uiURL(paths))
        guard case .invalid(let error, _)? = store.reloadIfChanged() else { Issue.record("not invalid"); return }
        #expect(error.messages.first?.hasPrefix("syntax:") == true)
        #expect(store.active(previousBrowser: nil).rules.map(\.name) == ["Acme", "kate.io"])
    }

    @Test func sidecarChangeIsNoticed() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        let store = ConfigStore(url: paths.config)
        store.reload()
        #expect(store.reloadIfChanged() == nil)
        try put(#"{ version: 1, rules: [{ host: "kate.io", target: "helium" }] }"#, uiURL(paths))
        #expect(store.reloadIfChanged() != nil)
        #expect(store.reloadIfChanged() == nil)
        try FileManager.default.removeItem(at: uiURL(paths))
        #expect(store.reloadIfChanged() != nil)
        #expect(store.uiSettings == UISettings())
    }

    @Test func hugeSidecarIsRejected() throws {
        let paths = try temporaryPaths()
        try put("// " + String(repeating: "x", count: ConfigStore.maxSize) + "\n{ version: 1 }", uiURL(paths))
        guard case .invalid(let error, nil) = ConfigStore(url: paths.config).reload() else { Issue.record("expected invalid"); return }
        #expect(error.messages.first?.hasPrefix("rules.ui.json5: larger than") == true)
    }

    @Test func explicitStoreWithoutSidecar() throws {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        try put("{", uiURL(paths))
        let store = ConfigStore(url: paths.config, uiURL: nil)
        guard case .loaded = store.reload() else { Issue.record("not loaded"); return }
        #expect(throws: ConfigError.self) { try store.saveUI(UISettings(), replacing: UISettings()) }
    }

    @Test func manualFileNamedLikeTheSidecarIsNotItsOwnSidecar() throws {
        let paths = try temporaryPaths()
        let url = paths.home.appendingPathComponent("rules.ui.json5")
        try put(manual, url)
        let store = ConfigStore(url: url)
        #expect(store.uiURL == nil)
        guard case .loaded = store.reload() else { Issue.record("not loaded"); return }
    }
}

@Suite struct UISaveTests {
    private func store() throws -> (ConfigStore, Paths) {
        let paths = try temporaryPaths()
        try put(manual, paths.config)
        let store = ConfigStore(url: paths.config)
        store.reload()
        return (store, paths)
    }

    @Test func savesWithoutTouchingManualFile() throws {
        let (store, paths) = try store()
        let before = try Data(contentsOf: paths.config)
        let settings = UISettings(profiles: [kate], rules: [UIRule(host: "kate.io", target: "kate")], tracking: false)
        try store.saveUI(settings, replacing: UISettings())
        #expect(try Data(contentsOf: paths.config) == before)
        #expect(try UISettings.parse(Data(contentsOf: uiURL(paths))) == settings)
        #expect(store.uiSettings == settings)
        #expect(!store.active(previousBrowser: nil).clean.tracking)
        let names = try FileManager.default.contentsOfDirectory(atPath: paths.config.deletingLastPathComponent().path).sorted()
        #expect(names == ["rules.ui.json5", "wend.json5"])
    }

    @Test func saveIsSeenByTheNextPoll() throws {
        let (store, _) = try store()
        try store.saveUI(UISettings(tracking: false), replacing: UISettings())
        #expect(store.reloadIfChanged() != nil)
        #expect(store.reloadIfChanged() == nil)
    }

    @Test func staleEditIsRejected() throws {
        let (store, paths) = try store()
        let first = UISettings(rules: [UIRule(host: "a.io", target: "helium")])
        try store.saveUI(first, replacing: UISettings())
        let second = UISettings(rules: [UIRule(host: "b.io", target: "helium")])
        #expect(throws: ConfigStore.StaleSettings.self) { try store.saveUI(second, replacing: UISettings()) }
        #expect(try UISettings.parse(Data(contentsOf: uiURL(paths))) == first)
        try store.saveUI(second, replacing: first)
        #expect(store.uiSettings == second)
    }

    @Test func editOnDiskSinceLastReloadIsStale() throws {
        let (store, paths) = try store()
        let other = UISettings(rules: [UIRule(host: "other.io", target: "helium")])
        try put(String(decoding: other.encoded(), as: UTF8.self), uiURL(paths))
        #expect(throws: ConfigStore.StaleSettings.self) {
            try store.saveUI(UISettings(tracking: false), replacing: store.uiSettings)
        }
        #expect(try UISettings.parse(Data(contentsOf: uiURL(paths))) == other)
    }

    @Test func invalidSettingsAreNotWritten() throws {
        let (store, paths) = try store()
        #expect(throws: ConfigError.self) {
            try store.saveUI(UISettings(rules: [UIRule(host: "a.io", target: "nobody")]), replacing: UISettings())
        }
        #expect(!FileManager.default.fileExists(atPath: uiURL(paths).path))
    }

    @Test func brokenSidecarOnDiskIsNotOverwritten() throws {
        let (store, paths) = try store()
        try put("{ broken", uiURL(paths))
        store.reload()
        #expect(throws: (any Error).self) { try store.saveUI(UISettings(tracking: false), replacing: store.uiSettings) }
        #expect(try String(contentsOf: uiURL(paths), encoding: .utf8) == "{ broken")
    }

    @Test func savingIntoAMissingDirectory() throws {
        let paths = try temporaryPaths()
        let store = ConfigStore(url: paths.config)
        store.reload()
        try store.saveUI(UISettings(ask: true), replacing: UISettings())
        #expect(FileManager.default.fileExists(atPath: uiURL(paths).path))
        #expect(!FileManager.default.fileExists(atPath: paths.config.path))
    }

    @Test func savingEmptySettingsRemovesNothingElse() throws {
        let (store, paths) = try store()
        try store.saveUI(UISettings(ask: true), replacing: UISettings())
        try store.saveUI(UISettings(), replacing: UISettings(ask: true))
        #expect(try UISettings.parse(Data(contentsOf: uiURL(paths))) == UISettings())
        #expect(FileManager.default.fileExists(atPath: paths.config.path))
    }
}
