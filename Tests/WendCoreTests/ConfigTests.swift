import Foundation
import Testing
@testable import WendCore

private func parse(_ text: String) throws(ConfigError) -> Config {
    try Config.parse(Data(text.utf8))
}

private func errors(_ text: String) -> [String] {
    do {
        _ = try parse(text)
        return []
    } catch {
        return error.messages
    }
}

/// A valid config to break one piece at a time.
private func config(targets: String = """
    { id: "acme", browser: "com.google.Chrome", profile: "Profile 2" },
    { id: "helium", browser: "net.imput.helium" },
    """, rules: String = "", extra: String = "", fallback: String = "helium") -> String {
    """
    {
      version: 1,
      fallback: "\(fallback)",
      \(extra)
      targets: [\(targets)],
      rules: [\(rules)],
    }
    """
}

@Suite struct ConfigDecodingTests {
    static let specExample: String = {
        let spec = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/SPEC.md")
        let text = (try? String(contentsOf: spec, encoding: .utf8)) ?? ""
        guard let start = text.range(of: "```json5\n"),
              let end = text.range(of: "```", range: start.upperBound..<text.endIndex) else { return "" }
        return String(text[start.upperBound..<end.lowerBound])
    }()

    @Test func specExampleDecodes() throws {
        let config = try parse(Self.specExample)
        #expect(config.version == 1)
        #expect(config.fallback == "helium")
        #expect(config.unmatched == .ask)
        #expect(config.clean.tracking)
        #expect(config.slackWorkspaces == [SlackWorkspace(domain: "northwind-team", id: "T0NORTHWND")])
        #expect(config.targets.map(\.id) == ["acme", "northwind", "helium", "slack", "telegram"])
        #expect(config.targets[0].kind == .browser(bundleID: "com.google.Chrome", profile: "Profile 2"))
        #expect(config.targets[3].kind == .app(bundleID: "com.tinyspeck.slackmacgap", rewrite: .slack))
        #expect(config.targets[3].elseTarget == "helium")
        #expect(config.rules.count == 5)
        #expect(config.rules[1].host == ["*.acme.atlassian.net", "gitlab.acme.io"])
        #expect(config.rules[2].path == ["/acme-inc/**"])
        #expect(config.rules[3].open == .ask)
        #expect(config.rules[0].open == .target("slack"))
        #expect(config.rules[0].sourceConfidence == .high)
    }

    @Test func singleValuesAndListsBothDecode() throws {
        let config = try parse(config(rules: """
            { name: "One", host: "a.acme.io", from: "com.tinyspeck.slackmacgap", modifiers: "shift", open: "acme" },
            { name: "Many", host: ["b.acme.io"], query: ["tab", "view=full"], modifiers: ["command", "control"],
              sourceConfidence: "any", open: "acme" },
            """))
        #expect(config.rules[0].host == ["a.acme.io"])
        #expect(config.rules[0].from == ["com.tinyspeck.slackmacgap"])
        #expect(config.rules[0].modifiers == [.shift])
        #expect(config.rules[1].query == ["tab", "view=full"])
        #expect(config.rules[1].modifiers == [.command, .control])
        #expect(config.rules[1].sourceConfidence == .any)
    }

    @Test func defaults() throws {
        let config = try parse(config())
        #expect(config.unmatched == .ask)
        #expect(config.clean.tracking)
        #expect(config.slackWorkspaces.isEmpty)
        #expect(config.rules.isEmpty)
    }
}

@Suite struct ConfigErrorTests {
    @Test func emptyFile() {
        #expect(errors("").first?.hasPrefix("syntax:") == true)
    }

    @Test func syntaxErrorHasLineAndColumn() {
        let messages = errors("{\n  version: 1,\n  fallback: 'x' 'y',\n}")
        #expect(messages.count == 1)
        #expect(messages[0].contains("line 3"))
        #expect(messages[0].contains("column"))
    }

    @Test func unknownTopLevelKey() {
        #expect(errors(config(extra: "unmatchd: \"ask\",")) == [#"unknown key "unmatchd""#])
    }

    @Test func unknownRuleKeyNamesTheRule() {
        let messages = errors(config(rules: #"{ name: "Acme tools", hots: "acme.io", open: "acme" },"#))
        #expect(messages == [#"rules[0] "Acme tools": unknown key "hots""#])
    }

    @Test func unknownTargetKey() {
        let messages = errors(config(targets: """
            { id: "acme", browser: "com.google.Chrome", profle: "Profile 2" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[0] "acme": unknown key "profle""#])
    }

    @Test func unknownNestedKey() {
        #expect(errors(config(extra: "clean: { tracking: true, utm: false },")) == [#"clean: unknown key "utm""#])
    }

    @Test func wrongType() {
        let messages = errors(config(extra: "clean: { tracking: \"yes\" },"))
        #expect(messages.count == 1)
        #expect(messages[0].hasPrefix("clean.tracking:"))
    }

    @Test func missingRequiredKey() {
        let messages = errors("{ version: 1, targets: [{ id: \"a\", browser: \"x.y\" }] }")
        #expect(messages == [#"missing key "fallback""#])
    }

    @Test func wrongVersion() {
        #expect(errors(config().replacingOccurrences(of: "version: 1", with: "version: 2")) == ["version: expected 1, found 2"])
    }

    @Test func targetPointingAtWend() {
        let messages = errors(config(targets: """
            { id: "self", browser: "dev.ndmik.wend" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[0] "self": "dev.ndmik.wend" is Wend itself"#])
    }

    @Test func targetPointingAtWendIgnoresCase() {
        let messages = errors(config(targets: """
            { id: "self", app: "Dev.Ndmik.Wend" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[0] "self": "Dev.Ndmik.Wend" is Wend itself"#])
    }

    @Test func targetNeedsExactlyOneKind() {
        let both = errors(config(targets: """
            { id: "x", browser: "com.google.Chrome", app: "com.google.Chrome" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(both == [#"targets[0] "x": needs exactly one of "browser" or "app""#])
        let none = errors(config(targets: """
            { id: "x" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(none == [#"targets[0] "x": needs exactly one of "browser" or "app""#])
    }

    @Test func profileOnlyOnBrowsersRewriteOnlyOnApps() {
        let messages = errors(config(targets: """
            { id: "x", app: "com.tinyspeck.slackmacgap", profile: "Default" },
            { id: "helium", browser: "net.imput.helium", rewrite: "slack" },
            """))
        #expect(messages == [
            #"targets[0] "x": "profile" needs "browser""#,
            #"targets[1] "helium": "rewrite" needs "app""#,
        ])
    }

    @Test(arguments: ["", "  ", "..", "../Default", "a/b"])
    func profileMustBeADirectoryName(_ profile: String) {
        let messages = errors(config(targets: """
            { id: "helium", browser: "net.imput.helium", profile: "\(profile)" },
            """))
        #expect(messages.contains { $0.contains("profile") })
    }

    @Test func profileUsesCanonicalBundleID() throws {
        let text = config(targets: """
            { id: "helium", browser: "com.google.chrome", profile: "Default" },
            """)
        #expect(try Config.parse(Data(text.utf8)).fallbackTarget?.bundleID == "com.google.Chrome")
    }

    @Test func impossibleHostPatternsAreRejected() {
        #expect(!HostPattern.isValid("ex!ample.com"))
        #expect(!HostPattern.isValid("*.ex!ample.com"))
    }

    @Test func unknownRewrite() {
        let messages = errors(config(targets: """
            { id: "x", app: "us.zoom.xos", rewrite: "zoom" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[0] "x": unknown rewrite "zoom" (slack, telegram)"#])
    }

    @Test func duplicateTargetIds() {
        let messages = errors(config(targets: """
            { id: "helium", browser: "com.google.Chrome" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[1] "helium": duplicate id"#])
    }

    @Test func reservedAndEmptyIds() {
        let messages = errors(config(targets: """
            { id: "ask", browser: "com.google.Chrome" },
            { id: "", browser: "com.google.Chrome" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [
            #"targets[0] "ask": "ask" is reserved"#,
            #"targets[1] "": id is empty"#,
        ])
    }

    @Test func missingTargets() {
        let messages = errors(config(
            targets: """
                { id: "slack", app: "com.tinyspeck.slackmacgap", rewrite: "slack", else: "chrome" },
                { id: "helium", browser: "net.imput.helium" },
                """,
            rules: #"{ name: "Acme tools", host: "acme.io", open: "acme2" },"#,
            extra: #"unmatched: "nope","#,
            fallback: "gone"))
        #expect(messages == [
            #"fallback: "gone" is not a target"#,
            #"unmatched: "nope" is not a target"#,
            #"targets[0] "slack": else "chrome" is not a target"#,
            #"rules[0] "Acme tools": open "acme2" is not a target"#,
        ])
    }

    @Test func fallbackMustBeABrowser() {
        let messages = errors(config(
            targets: """
                { id: "slack", app: "com.tinyspeck.slackmacgap" },
                { id: "helium", browser: "net.imput.helium" },
                """,
            fallback: "slack"))
        #expect(messages == [#"fallback: "slack" is not a browser target"#])
    }

    @Test func elseCycle() {
        let messages = errors(config(targets: """
            { id: "a", app: "com.tinyspeck.slackmacgap", else: "b" },
            { id: "b", app: "com.tdesktop.Telegram", else: "a" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [
            #"targets[0] "a": else chain loops: a → b → a"#,
            #"targets[1] "b": else chain loops: b → a → b"#,
        ])
    }

    @Test func elseSelf() {
        let messages = errors(config(targets: """
            { id: "a", app: "com.tinyspeck.slackmacgap", else: "a" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(messages == [#"targets[0] "a": else chain loops: a → a"#])
    }

    @Test func elseChainOfThreeIsFineFourIsNot() {
        let three = errors(config(targets: """
            { id: "a", app: "com.tinyspeck.slackmacgap", else: "b" },
            { id: "b", app: "com.tdesktop.Telegram", else: "c" },
            { id: "c", app: "us.zoom.xos", else: "helium" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(three.isEmpty)
        let four = errors(config(targets: """
            { id: "a", app: "com.tinyspeck.slackmacgap", else: "b" },
            { id: "b", app: "com.tdesktop.Telegram", else: "c" },
            { id: "c", app: "us.zoom.xos", else: "d" },
            { id: "d", app: "com.figma.Desktop", else: "helium" },
            { id: "helium", browser: "net.imput.helium" },
            """))
        #expect(four == [#"targets[0] "a": else chain longer than 3: a → b → c → d → helium"#])
    }

    @Test func ruleProblems() {
        let messages = errors(config(rules: """
            { name: "", host: "acme.io", open: "acme" },
            { name: "Everything", open: "acme" },
            { name: "Empty", host: [], open: "acme" },
            { name: "Bad host", host: ["acme.*.io", "https://acme.io", "*acme.io"], open: "acme" },
            { name: "Bad path", host: "acme.io", path: "acme-inc/**", open: "acme" },
            { name: "Bad query", host: "acme.io", query: "", open: "acme" },
            """))
        #expect(messages == [
            "rules[0]: name is empty",
            #"rules[1] "Everything": no condition; use "unmatched" for links no rule takes"#,
            #"rules[2] "Empty": "host" is empty"#,
            #"rules[3] "Bad host": "acme.*.io" is not a host or *.host pattern"#,
            #"rules[3] "Bad host": "https://acme.io" is not a host or *.host pattern"#,
            #"rules[3] "Bad host": "*acme.io" is not a host or *.host pattern"#,
            #"rules[4] "Bad path": path "acme-inc/**" must start with "/""#,
            #"rules[5] "Bad query": "query" has an empty item"#,
        ])
    }

    @Test func optionIsReserved() {
        let messages = errors(config(rules: #"{ name: "Alt", host: "acme.io", modifiers: "option", open: "acme" },"#))
        #expect(messages == [#"rules[0] "Alt": "option" is reserved: held, it always opens the picker"#])
    }

    @Test func unknownModifierAndConfidence() {
        let messages = errors(config(rules: """
            { name: "Fn", host: "acme.io", modifiers: "fn", open: "acme" },
            { name: "Low", host: "acme.io", sourceConfidence: "low", open: "acme" },
            """))
        #expect(messages == [
            #"rules[0] "Fn": unknown modifier "fn" (shift, command, control)"#,
            #"rules[1] "Low": unknown sourceConfidence "low" (high, any)"#,
        ])
    }

    @Test func slackWorkspaceIds() {
        let messages = errors(config(extra: #"slackWorkspaces: [{ domain: "acme", id: "C123" }, { domain: "", id: "T1" }],"#))
        #expect(messages == [
            #"slackWorkspaces[0] "acme": id "C123" must start with "T""#,
            #"slackWorkspaces[1] "": domain is empty"#,
        ])
    }

    @Test func manyErrorsAreAllReported() {
        let messages = errors(config(
            targets: #"{ id: "helium", browser: "net.imput.helium" }, { id: "helium", browser: "dev.ndmik.wend" },"#,
            rules: #"{ name: "R", host: "acme.io", open: "acme" },"#))
        #expect(messages.count == 3)
    }
}

/// Gate 2: a config error can quote a pasted URL; the log keeps only where the problem is (hard rule 4).
@Suite struct ConfigErrorLogTests {
    @Test func logLineNamesPlacesOnly() {
        let error = ConfigError([
            "rules[3] \"Acme\": \"https://acme.example/private?token=abc#frag\" is not a host or *.host pattern",
            "fallback: \"nope\" is not a target",
            "line 3, column 5: unexpected character",
            "version must be 1",
        ])
        #expect(error.logLine == "config error: rules[3] \"Acme\"; fallback; line 3, column 5; config")
        #expect(!error.logLine.contains("token"))
    }
}
