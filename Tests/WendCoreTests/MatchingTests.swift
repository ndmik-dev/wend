import Foundation
import Testing
@testable import WendCore

private func link(_ text: String) -> Link {
    try! Link.parse(text).get()
}

private func config(_ rules: [Rule], unmatched: Open = .ask) -> Config {
    Config(fallback: "helium", unmatched: unmatched, targets: [
        Target(id: "helium", kind: .browser(bundleID: "net.imput.helium", profile: nil)),
        Target(id: "acme", kind: .browser(bundleID: "com.google.Chrome", profile: "Profile 2")),
        Target(id: "northwind", kind: .browser(bundleID: "com.google.Chrome", profile: "Profile 3")),
    ], rules: rules)
}

private let slack = Source(bundleID: "com.tinyspeck.slackmacgap", confidence: .high)

@Suite struct HostMatchingTests {
    private let wildcard = Rule(name: "Acme", host: ["*.acme.com"], open: .target("acme"))

    @Test(arguments: ["https://acme.com/", "https://www.acme.com/", "https://a.b.acme.com/x", "https://ACME.COM./",
                      "https://kate@acme.com:8443/"])
    func wildcardMatches(text: String) {
        #expect(wildcard.matches(link(text), LinkContext()))
    }

    @Test(arguments: ["https://notacme.com/", "https://acme.com.evil.io/", "https://acme.co/", "https://acme.com@evil.io/",
                      "https://evil.io/acme.com", "https://evil.io/?h=acme.com", "https://evil.io/#acme.com",
                      "https://xacme.com/", "https://acme.comm/", "https://com/"])
    func wildcardDoesNotMatch(text: String) {
        #expect(!wildcard.matches(link(text), LinkContext()))
    }

    @Test func exactHostIsExact() {
        let rule = Rule(name: "Exact", host: ["acme.com"], open: .target("acme"))
        #expect(rule.matches(link("https://ACME.com/"), LinkContext()))
        #expect(!rule.matches(link("https://www.acme.com/"), LinkContext()))
        #expect(!rule.matches(link("https://acme.com.evil.io/"), LinkContext()))
    }

    @Test func patternsAreNormalisedLikeHosts() {
        let rule = Rule(name: "IDN", host: ["*.BÜCHER.de.", "Localhost"], open: .target("acme"))
        #expect(rule.matches(link("https://shop.xn--bcher-kva.de/"), LinkContext()))
        #expect(rule.matches(link("https://bücher.de/"), LinkContext()))
        #expect(rule.matches(link("http://localhost:3000/"), LinkContext()))
    }

    @Test func ipAddresses() {
        let rule = Rule(name: "Local", host: ["127.0.0.1"], open: .target("helium"))
        #expect(rule.matches(link("http://127.0.0.1:3000/"), LinkContext()))
        #expect(!rule.matches(link("http://127.0.0.10/"), LinkContext()))
    }
}

@Suite struct PathAndQueryMatchingTests {
    @Test(arguments: [
        ("/acme-inc/**", "/acme-inc/repo/pull/1", true),
        ("/acme-inc/**", "/acme-inc/", true),
        ("/acme-inc/**", "/acme-inc", true),
        ("/acme-inc/**", "/acme-incorporated/x", false),
        ("/acme-inc/**", "/other/acme-inc/x", false),
        ("/acme-inc/*", "/acme-inc/repo", true),
        ("/acme-inc/*", "/acme-inc/repo/issues", false),
        ("/*/settings", "/acme/settings", true),
        ("/*/settings", "/acme/x/settings", false),
        ("/**/settings", "/acme/x/settings", true),
        ("/docs", "/docs", true),
        ("/docs", "/docs/", false),
        ("/docs", "/Docs", false),
        ("/", "", true),
        ("/a%20b/*", "/a%20b/x", true),
        ("/**", "/anything/at/all", true),
    ])
    func glob(pattern: String, path: String, expected: Bool) {
        let rule = Rule(name: "Path", path: [pattern], open: .target("acme"))
        #expect(rule.matches(link("https://acme.io\(path)"), LinkContext()) == expected)
    }

    /// The same path can be written several ways; a rule matches whichever form it and the link use.
    @Test(arguments: [
        ("/проєкт/**", "/%D0%BF%D1%80%D0%BE%D1%94%D0%BA%D1%82/x", true),
        ("/проєкт/**", "/%d0%bf%d1%80%d0%be%d1%94%d0%ba%d1%82/x", true),
        ("/проєкт/**", "/проєкт/x", true),
        ("/проєкт/**", "/проєкт", true),
        ("/проєкт/**", "/проєкт/%d0%bf", true),
        ("/%D0%BF/**", "/п/%7Ekate", true),
        ("/~kate/**", "/%7Ekate/x", true),
        ("/%7ekate/**", "/~kate/x", true),
        ("/%d0%bf/**", "/%D0%BF/x", true),
        ("/my docs/**", "/my%20docs/x", true),
        ("/100%/**", "/100%25/x", true),
        ("/a/**", "/a%2Fb", false),
        ("/a/b", "/a%2Fb", false),
        ("/a%2fb", "/a%2Fb", true),
        ("/%41cme/**", "/Acme/x", true),
        ("/%41cme/**", "/acme/x", false),
        ("/Проєкт/**", "/проєкт/x", false),
        ("/%2A/**", "/acme/x", false),
    ])
    func equivalentEncodingsMatch(pattern: String, path: String, expected: Bool) {
        let rule = Rule(name: "Path", path: [pattern], open: .target("acme"))
        #expect(rule.matches(link("https://acme.io\(path)"), LinkContext()) == expected)
    }

    @Test(arguments: ["/проєкт/100%/a b", "/%2%35", "/%d0%bf/%7e/%2f/*", "/a[1]/{x}"])
    func canonicalPathIsStable(path: String) {
        let once = Link.canonicalPath(path)
        #expect(Link.canonicalPath(once) == once)
    }

    @Test func coverageSeesEquivalentEncodings() {
        func rule(_ path: String) -> Rule { Rule(name: path, host: ["acme.io"], path: [path], open: .target("acme")) }
        #expect(rule("/проєкт/**").covers(rule("/%d0%bf%d1%80%d0%be%d1%94%d0%ba%d1%82/x")))
        #expect(rule("/%7Ekate/**").covers(rule("/~kate/**")))
        #expect(!rule("/a/**").covers(rule("/a%2Fb")))
    }

    @Test func queryKeyOrKeyValueOnEncodedItems() {
        let key = Rule(name: "Key", query: ["tab"], open: .target("acme"))
        #expect(key.matches(link("https://acme.io/?x=1&tab=2"), LinkContext()))
        #expect(key.matches(link("https://acme.io/?tab"), LinkContext()))
        #expect(!key.matches(link("https://acme.io/?table=1"), LinkContext()))
        #expect(!key.matches(link("https://acme.io/#tab"), LinkContext()))
        let pair = Rule(name: "Pair", query: ["q=a%2Bb"], open: .target("acme"))
        #expect(pair.matches(link("https://acme.io/?q=a%2Bb"), LinkContext()))
        #expect(!pair.matches(link("https://acme.io/?q=a+b"), LinkContext()))
        #expect(!pair.matches(link("https://acme.io/?q=a%2Bbc"), LinkContext()))
    }
}

@Suite struct SourceAndModifierMatchingTests {
    private let fromSlack = Rule(name: "Slack", from: ["com.tinyspeck.slackmacgap"], open: .target("acme"))

    @Test func source() {
        #expect(fromSlack.matches(link("https://acme.io/"), LinkContext(source: slack)))
        #expect(fromSlack.matches(link("https://acme.io/"), LinkContext(source: Source(bundleID: "com.TinySpeck.slackmacgap", confidence: .high))))
        #expect(!fromSlack.matches(link("https://acme.io/"), LinkContext(source: Source(bundleID: "com.apple.iCal", confidence: .high))))
        #expect(!fromSlack.matches(link("https://acme.io/"), LinkContext(source: nil)))
    }

    @Test func lowConfidenceNeedsAny() {
        let low = LinkContext(source: Source(bundleID: "com.tinyspeck.slackmacgap", confidence: .low))
        #expect(!fromSlack.matches(link("https://acme.io/"), low))
        var any = fromSlack
        any.sourceConfidence = .any
        #expect(any.matches(link("https://acme.io/"), low))
    }

    @Test func modifiersAnyOf() {
        let rule = Rule(name: "Shift", modifiers: [.shift, .command], open: .target("acme"))
        #expect(rule.matches(link("https://acme.io/"), LinkContext(modifiers: [.shift])))
        #expect(rule.matches(link("https://acme.io/"), LinkContext(modifiers: [.command, .control])))
        #expect(!rule.matches(link("https://acme.io/"), LinkContext(modifiers: [.control])))
        #expect(!rule.matches(link("https://acme.io/"), LinkContext()))
    }

    @Test func allConditionsMustMatch() {
        let rule = Rule(name: "All", host: ["*.acme.io"], path: ["/x/**"], from: ["com.tinyspeck.slackmacgap"], open: .target("acme"))
        #expect(rule.matches(link("https://a.acme.io/x/1"), LinkContext(source: slack)))
        #expect(!rule.matches(link("https://a.acme.io/y/1"), LinkContext(source: slack)))
        #expect(!rule.matches(link("https://a.acme.io/x/1"), LinkContext()))
        #expect(!rule.matches(link("https://a.northwind.io/x/1"), LinkContext(source: slack)))
    }

    @Test func listsAreAnyOf() {
        let rule = Rule(name: "Any", host: ["acme.io", "northwind.io"], from: ["com.apple.iCal", "com.tinyspeck.slackmacgap"],
                        open: .target("acme"))
        #expect(rule.matches(link("https://northwind.io/"), LinkContext(source: slack)))
    }
}

@Suite struct EvaluationTests {
    private let rules = [
        Rule(name: "Acme", host: ["*.acme.io"], open: .target("acme")),
        Rule(name: "Acme from Slack", host: ["*.acme.io"], from: ["com.tinyspeck.slackmacgap"], open: .target("northwind")),
        Rule(name: "Meet", host: ["meet.google.com"], open: .ask),
    ]

    @Test func firstMatchDecidesAllMatchesListed() {
        let result = evaluate(link("https://x.acme.io/"), LinkContext(source: slack), config(rules))
        #expect(result.decision == .target("acme"))
        #expect(result.decidingRule == 0)
        #expect(result.matches == [0, 1])
        #expect(!result.optionHeld)
    }

    @Test func askRule() {
        let result = evaluate(link("https://meet.google.com/abc"), LinkContext(), config(rules))
        #expect(result.decision == .ask)
        #expect(result.decidingRule == 2)
    }

    @Test func unmatchedUsesConfig() {
        #expect(evaluate(link("https://elsewhere.io/"), LinkContext(), config(rules)).decision == .ask)
        let result = evaluate(link("https://elsewhere.io/"), LinkContext(), config(rules, unmatched: .target("helium")))
        #expect(result.decision == .target("helium"))
        #expect(result.decidingRule == nil)
        #expect(result.matches.isEmpty)
    }

    @Test func optionForcesAskButKeepsMatches() {
        let result = evaluate(link("https://x.acme.io/"), LinkContext(source: slack, option: true), config(rules))
        #expect(result.decision == .ask)
        #expect(result.decidingRule == nil)
        #expect(result.optionHeld)
        #expect(result.matches == [0, 1])
    }

    @Test func reportsExplainEveryMiss() {
        let result = evaluate(link("https://northwind.io/x"), LinkContext(source: Source(bundleID: "com.apple.iCal", confidence: .low)),
                              config(rules))
        #expect(result.reports.map(\.matched) == [false, false, false])
        #expect(result.reports[0].misses == [#"host northwind.io is not *.acme.io"#])
        #expect(result.reports[1].misses == [
            #"host northwind.io is not *.acme.io"#,
            #"source com.apple.iCal has low confidence; the rule needs sourceConfidence: "any""#,
        ])
        let unknown = evaluate(link("https://x.acme.io/"), LinkContext(), config([
            Rule(name: "R", path: ["/a/*"], query: ["tab"], from: ["com.x"], modifiers: [.shift], open: .target("acme")),
        ]))
        #expect(unknown.reports[0].misses == [
            #"path / is not /a/*"#,
            #"query has no tab"#,
            #"source unknown"#,
            #"none of shift held"#,
        ])
    }

    @Test func reportForWrongSource() {
        let result = evaluate(link("https://x.acme.io/"), LinkContext(source: Source(bundleID: "com.apple.iCal", confidence: .high)),
                              config(rules))
        #expect(result.reports[1].misses == [#"source com.apple.iCal is not com.tinyspeck.slackmacgap"#])
    }
}
