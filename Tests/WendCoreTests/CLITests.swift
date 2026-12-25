import Foundation
import Testing
@testable import WendCore

private struct Lookup: BrowserLookup {
    let apps: [(String, String, String)] = [
        ("/Applications/Google Chrome.app", "com.google.Chrome", "Google Chrome"),
        ("/Applications/Helium.app", "net.imput.helium", "Helium"),
        ("/Applications/Wend.app", "dev.ndmik.wend", "Wend"),
    ]
    func httpsHandlers() -> [URL] { apps.map { URL(fileURLWithPath: $0.0) } }
    func bundle(at url: URL) -> (bundleID: String, name: String)? {
        apps.first { $0.0 == url.path }.map { (bundleID: $0.1, name: $0.2) }
    }
}

private func home(config: String? = ConfigDecodingTests.specExample, chrome: Bool = true) throws -> Paths {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wend-cli-\(UUID().uuidString)")
    let paths = Paths(home: root)
    let support = paths.applicationSupport
    func put(_ text: String, _ relative: String) throws {
        let url = support.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    if chrome {
        try put(#"{ "profile": { "info_cache": { "Default": { "name": "Kate" }, "Profile 2": { "name": "Acme" }, "Profile 3": { "name": "Northwind" } } } }"#,
                "Google/Chrome/Local State")
    }
    try put(#"{ "profile": { "info_cache": { "Default": { "name": "Person 1" } } } }"#, "net.imput.helium/Local State")
    try put(#"{ "workspaces": { "T0ACME0001": { "domain": "acme", "id": "T0ACME0001", "name": "Acme" } } }"#,
            "Slack/storage/root-state.json")
    if let config {
        try FileManager.default.createDirectory(at: paths.config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(config.utf8).write(to: paths.config)
    }
    return paths
}

private func run(_ arguments: [String], _ paths: Paths, handlers: (String?, String?) = ("com.google.Chrome", "com.google.Chrome"),
                 previous: String? = "com.google.Chrome") -> CLIResult {
    CLI.run(arguments, CLIEnvironment(paths: paths, lookup: Lookup(), handlers: { handlers }, previousBrowser: previous))
}

@Suite struct CLITestCommandTests {
    @Test func slackLinkWithKnownWorkspace() throws {
        let result = run(["test", "https://acme.slack.com/archives/C0ACME00001/p1796023230542609?utm_source=x",
                          "--from", "com.tinyspeck.slackmacgap"], try home())
        #expect(result.code == 0)
        #expect(result.stdout == """
            link      https://acme.slack.com/archives/C0ACME00001/p1796023230542609
            cleaned   tracking parameters removed
            source    com.tinyspeck.slackmacgap
            rule      Slack
            target    slack
            handoff   slack: open slack://channel?team=T0ACME0001&id=C0ACME00001&message=1796023230.542609 with com.tinyspeck.slackmacgap

            """)
    }

    @Test func slackRewriteMissFallsToElse() throws {
        let result = run(["test", "https://acme.slack.com/help"], try home())
        #expect(result.stdout == """
            link      https://acme.slack.com/help
            rule      Slack
            target    slack
            handoff   slack: rewrite does not apply
                      helium: open https://acme.slack.com/help with net.imput.helium

            """)
    }

    @Test func chromeProfile() throws {
        let result = run(["test", "https://jira.acme.atlassian.net/browse/AC-1"], try home())
        #expect(result.stdout == """
            link      https://jira.acme.atlassian.net/browse/AC-1
            rule      Acme tools
            target    acme
            handoff   acme: com.google.Chrome "--profile-directory=Profile 2" -- https://jira.acme.atlassian.net/browse/AC-1

            """)
    }

    @Test func askAndUnmatched() throws {
        let paths = try home()
        #expect(run(["test", "https://meet.google.com/abc-defg-hij"], paths).stdout == """
            link      https://meet.google.com/abc-defg-hij
            rule      Meet
            target    ask: the picker opens

            """)
        #expect(run(["test", "https://example.org/"], paths).stdout == """
            link      https://example.org/
            rule      none
            target    ask: the picker opens

            """)
    }

    @Test func profileNotListedAndAllFailing() throws {
        let config = """
            { version: 1, fallback: "helium",
              targets: [{ id: "gone", browser: "com.google.Chrome", profile: "Profile 9" }, { id: "helium", browser: "net.imput.helium" }],
              rules: [{ name: "Gone", host: "acme.io", open: "gone" }] }
            """
        #expect(run(["test", "https://acme.io/"], try home(config: config)).stdout == """
            link      https://acme.io/
            rule      Gone
            target    gone
            handoff   gone: profile Profile 9 is not listed in the browser's Local State
                      helium (fallback): open https://acme.io/ with net.imput.helium

            """)
    }

    @Test func modifierAndOtherConfig() throws {
        let other = """
            { version: 1, fallback: "helium", targets: [{ id: "helium", browser: "net.imput.helium" }],
              rules: [{ name: "Shift", host: "acme.io", modifiers: "shift", open: "helium" }] }
            """
        let paths = try home()
        let file = paths.home.appendingPathComponent("variant.json5")
        try Data(other.utf8).write(to: file)
        let result = run(["test", "https://acme.io/", "--mod", "shift", "--config", file.path], paths)
        #expect(result.stdout.contains("rule      Shift\n"))
        #expect(result.stdout.contains("modifiers shift\n"))
    }

    @Test func droppedAndInvalid() throws {
        let paths = try home()
        let dropped = run(["test", "javascript:alert(1)"], paths)
        #expect(dropped.stdout == "dropped   not http(s): javascript\n")
        #expect(dropped.code == 1)
        let invalid = run(["test", "https://acme.io/a b"], paths)
        #expect(invalid.stdout == "picker    contains whitespace or control characters; Copy only\n")
    }

    @Test func noConfigFile() throws {
        let result = run(["test", "https://acme.io/"], try home(config: nil))
        #expect(result.stdout == """
            config    none: every link asks, the fallback is com.google.Chrome
            link      https://acme.io/
            rule      none
            target    ask: the picker opens

            """)
    }

    @Test func invalidConfigIsAnError() throws {
        let result = run(["test", "https://acme.io/"], try home(config: "{ version: 1 }"))
        #expect(result.code == 1)
        #expect(result.stderr.contains("missing key \"fallback\""))
    }

    @Test func helpAndVersion() throws {
        let paths = try home(config: nil)
        for flag in ["--help", "-h"] {
            let result = run([flag], paths)
            #expect(result.code == 0)
            #expect(result.stdout.contains("wend explain"))
        }
        #expect(run(["--version"], paths).stdout == "wend 0.2.1\n")
    }

    @Test func usageErrors() throws {
        let paths = try home()
        #expect(run([], paths).code == 64)
        #expect(run(["test"], paths).code == 64)
        #expect(run(["test", "https://a.io", "--mod", "option"], paths).stderr.contains("Option always opens the picker"))
        #expect(run(["test", "https://a.io", "--mod", "fn"], paths).code == 64)
        #expect(run(["frobnicate"], paths).code == 64)
        #expect(run(["test", "https://a.io", "--from"], paths).code == 64)
    }
}

@Suite struct CLIExplainTests {
    @Test func explainListsEveryRule() throws {
        let result = run(["explain", "https://gitlab.acme.io/acme/x"], try home())
        #expect(result.stdout == """
            link      https://gitlab.acme.io/acme/x
            rule      Acme tools
            target    acme
            handoff   acme: com.google.Chrome "--profile-directory=Profile 2" -- https://gitlab.acme.io/acme/x
            rules     [0] "Slack": host gitlab.acme.io is not *.slack.com
                      [1] "Acme tools": matched
                      [2] "Acme GitHub": host gitlab.acme.io is not github.com; path /acme/x is not /acme-inc/**
                      [3] "Meet": host gitlab.acme.io is not meet.google.com
                      [4] "Local dev": host gitlab.acme.io is not localhost or 127.0.0.1

            """)
    }

    @Test func jsonOutput() throws {
        let result = run(["explain", "https://github.com/acme-inc/repo?utm_source=x", "--json"], try home())
        let object = try #require(try JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        #expect(object["link"] as? String == "https://github.com/acme-inc/repo")
        #expect(object["cleaned"] as? Bool == true)
        #expect(object["decision"] as? String == "handoff")
        #expect(object["rule"] as? String == "Acme GitHub")
        #expect(object["target"] as? String == "acme")
        let handoff = try #require(object["handoff"] as? [[String: Any]])
        let plan = try #require(handoff.first?["plan"] as? [String: Any])
        #expect(plan["kind"] as? String == "profile")
        #expect(plan["arguments"] as? [String] == ["--profile-directory=Profile 2", "--", "https://github.com/acme-inc/repo"])
        #expect((object["rules"] as? [Any])?.count == 5)
        let test = run(["test", "https://github.com/acme-inc/repo", "--json"], try home())
        #expect((try JSONSerialization.jsonObject(with: Data(test.stdout.utf8)) as? [String: Any])?["rules"] == nil)
    }
}

@Suite struct CLIOtherCommandTests {
    @Test func validate() throws {
        let good = run(["validate"], try home())
        #expect(good.code == 0)
        #expect(good.stdout.hasPrefix("ok: "))
        let bad = run(["validate"], try home(config: "{ version: 2, fallback: \"x\", targets: [] }"))
        #expect(bad.code == 1)
        #expect(bad.stderr == "version: expected 1, found 2\nfallback: \"x\" is not a target\n")
        let json = run(["validate", "--json"], try home(config: "{ nope"))
        #expect(json.code == 1)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any])
        #expect(object["valid"] as? Bool == false)
        #expect((object["errors"] as? [String])?.first?.hasPrefix("syntax:") == true)
        let missing = run(["validate"], try home(config: nil))
        #expect(missing.code == 1)
        #expect(missing.stderr.contains("no config"))
    }

    @Test func profiles() throws {
        let result = run(["profiles"], try home())
        #expect(result.stdout == """
            Google Chrome  com.google.Chrome
              Default    Kate
              Profile 2  Acme
              Profile 3  Northwind
            Helium  net.imput.helium
              Default  Person 1
            Slack workspaces
              acme  T0ACME0001

            """)
    }

    @Test func doctor() throws {
        let result = run(["doctor"], try home(chrome: false), handlers: ("dev.ndmik.wend", "com.google.Chrome"))
        #expect(result.stdout == """
            http      dev.ndmik.wend
            https     com.google.Chrome: not Wend
            previous  com.google.Chrome
            config    ok
            sources   Google Chrome profiles: Local State not found. Write profiles in the config by hand, or grant Wend Full Disk Access.
                      Helium profiles: ok (1)
                      Slack workspaces: ok (1)

            """)
    }

    @Test func doctorWithBrokenConfig() throws {
        let result = run(["doctor"], try home(config: "{"), handlers: ("dev.ndmik.wend", "dev.ndmik.wend"), previous: nil)
        #expect(result.stdout.contains("previous  none\n"))
        #expect(result.stdout.contains("config    syntax:"))
    }

    @Test func initUsesCurrentBrowserBeforeWendBecomesDefault() throws {
        let paths = try home(config: nil)
        let result = run(["init"], paths, handlers: (nil, "net.imput.helium"), previous: nil)
        #expect(result.code == 0)
        let config = try Config.parse(Data(contentsOf: paths.config))
        #expect(config.fallbackTarget?.bundleID == "net.imput.helium")
    }

    @Test func initWritesOnce() throws {
        let paths = try home(config: nil)
        let first = run(["init"], paths, previous: "net.imput.helium")
        #expect(first.code == 0)
        #expect(first.stdout == "wrote \(paths.config.path)\n")
        let config = try Config.parse(Data(contentsOf: paths.config))
        #expect(config.fallbackTarget?.bundleID == "net.imput.helium")
        #expect(config.targets.contains { $0.kind == .browser(bundleID: "com.google.Chrome", profile: "Profile 2") })
        let again = run(["init"], paths)
        #expect(again.code == 1)
        #expect(again.stderr.contains("already exists"))
        #expect(run(["init", "--json"], paths).code == 64)
    }
}

@Suite struct CLISettingsFileTests {
    private func sidecar(_ text: String, _ paths: Paths) throws {
        try Data(text.utf8).write(to: ConfigStore.uiURL(next: paths.config))
    }

    @Test func testUsesManualThenSettingsRules() throws {
        let paths = try home()
        try sidecar(#"{ version: 1, rules: [{ host: "github.com", target: "northwind" }, { host: "kate.io", folder: "/docs", target: "northwind" }] }"#, paths)
        let manual = run(["test", "https://github.com/acme-inc/repo"], paths)
        #expect(manual.stdout.contains("rule      Acme GitHub\n"))
        let ui = run(["test", "https://kate.io/docs/a"], paths)
        #expect(ui.stdout.contains("rule      kate.io/docs\ntarget    northwind\n"))
    }

    @Test func explicitConfigIgnoresSettingsFile() throws {
        let paths = try home()
        try sidecar(#"{ version: 1, rules: [{ host: "kate.io", target: "northwind" }] }"#, paths)
        let result = run(["test", "https://kate.io", "--config", paths.config.path], paths)
        #expect(result.stdout.contains("rule      none\n"))
        try sidecar("{", paths)
        #expect(run(["validate", "--config", paths.config.path], paths).code == 0)
    }

    @Test func validateChecksBoth() throws {
        let paths = try home()
        try sidecar(#"{ version: 1, rules: [{ host: "kate.io", target: "nobody" }] }"#, paths)
        let bad = run(["validate"], paths)
        #expect(bad.code == 1)
        #expect(bad.stderr == "rules.ui.json5 rules[0]: target \"nobody\" is not a target\n")
        try sidecar(#"{ version: 1, rules: [{ host: "kate.io", target: "northwind" }] }"#, paths)
        let good = run(["validate"], paths)
        #expect(good.code == 0)
        #expect(good.stdout == "ok: \(paths.config.path)\nok: \(ConfigStore.uiURL(next: paths.config).path)\n")
    }

    @Test func settingsOnly() throws {
        let paths = try home(config: nil)
        try FileManager.default.createDirectory(at: paths.config.deletingLastPathComponent(), withIntermediateDirectories: true)
        try sidecar(#"{ version: 1, profiles: [{ id: "kate", name: "Kate", bundleID: "com.google.Chrome", directory: "Default" }], rules: [{ host: "kate.io", target: "kate" }] }"#, paths)
        let result = run(["test", "https://kate.io"], paths)
        #expect(result.stdout.contains("target    kate\n"))
        #expect(!result.stdout.contains("config    none"))
        let validate = run(["validate"], paths)
        #expect(validate.code == 0)
        #expect(validate.stdout == "ok: \(ConfigStore.uiURL(next: paths.config).path)\n")
        #expect(run(["doctor"], paths).stdout.contains("config    ok\n"))
    }

    @Test func doctorReportsSettingsError() throws {
        let paths = try home()
        try sidecar("{", paths)
        #expect(run(["doctor"], paths).stdout.contains("config    rules.ui.json5 syntax:"))
    }
}
