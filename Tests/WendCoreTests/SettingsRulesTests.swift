import Foundation
import Testing
@testable import WendCore

private func rule(_ host: [String]? = nil, path: [String]? = nil, query: [String]? = nil, from: [String]? = nil,
                  confidence: SourceConfidence = .high, modifiers: [Modifier]? = nil, open: String = "acme") -> Rule {
    Rule(name: "r", host: host, path: path, query: query, from: from, sourceConfidence: confidence, modifiers: modifiers,
         open: .target(open))
}

private let slack = "com.tinyspeck.slackmacgap"
private let calendar = "com.apple.iCal"

@Suite struct RuleCoverageTests {
    @Test func sameHostCovers() {
        #expect(rule(["github.com"]).covers(rule(["GitHub.com"])))
    }

    @Test func differentHostDoesNotCover() {
        #expect(!rule(["github.com"]).covers(rule(["gitlab.com"])))
        #expect(!rule(["github.com"]).covers(rule(["www.github.com"])))
    }

    @Test func wildcardCoversDomainAndSubdomains() {
        #expect(rule(["*.acme.io"]).covers(rule(["acme.io"])))
        #expect(rule(["*.acme.io"]).covers(rule(["jira.acme.io"])))
        #expect(rule(["*.acme.io"]).covers(rule(["*.jira.acme.io"])))
        #expect(!rule(["*.acme.io"]).covers(rule(["notacme.io"])))
        #expect(!rule(["acme.io"]).covers(rule(["*.acme.io"])))
    }

    @Test func everyHostOfTheLaterRuleMustBeCovered() {
        #expect(rule(["a.io", "b.io"]).covers(rule(["b.io"])))
        #expect(!rule(["a.io"]).covers(rule(["a.io", "b.io"])))
    }

    @Test func noConditionCoversEverything() {
        #expect(rule().covers(rule(["acme.io"], path: ["/x/**"], from: [slack])))
        #expect(!rule(["acme.io"]).covers(rule()))
    }

    @Test func folderCoversItsSubfolders() {
        let acme = rule(["github.com"], path: ["/acme", "/acme/**"])
        #expect(acme.covers(rule(["github.com"], path: ["/acme/design", "/acme/design/**"])))
        #expect(acme.covers(rule(["github.com"], path: ["/acme", "/acme/**"])))
        #expect(!acme.covers(rule(["github.com"], path: ["/acme-inc", "/acme-inc/**"])))
        #expect(!acme.covers(rule(["github.com"])))
    }

    @Test func hostWithoutFolderCoversAnyFolder() {
        #expect(rule(["github.com"]).covers(rule(["github.com"], path: ["/acme/**"])))
    }

    @Test func globsAreCoveredOnlyWhenProvable() {
        #expect(rule(["a.io"], path: ["/**"]).covers(rule(["a.io"], path: ["/x/*/y"])))
        #expect(rule(["a.io"], path: ["/x/**"]).covers(rule(["a.io"], path: ["/x/*/y"])))
        #expect(!rule(["a.io"], path: ["/x/**"]).covers(rule(["a.io"], path: ["/x*"])))
        #expect(!rule(["a.io"], path: ["/x/*"]).covers(rule(["a.io"], path: ["/x/y/z"])))
        #expect(rule(["a.io"], path: ["/x/*"]).covers(rule(["a.io"], path: ["/x/*"])))
    }

    @Test func sourceMustBeCovered() {
        #expect(rule(["a.io"]).covers(rule(["a.io"], from: [slack])))
        #expect(rule(["a.io"], from: [slack]).covers(rule(["a.io"], from: ["COM.tinyspeck.slackmacgap"])))
        #expect(!rule(["a.io"], from: [slack]).covers(rule(["a.io"], from: [calendar])))
        #expect(!rule(["a.io"], from: [slack]).covers(rule(["a.io"])))
    }

    @Test func highConfidenceDoesNotCoverAny() {
        #expect(!rule(["a.io"], from: [slack]).covers(rule(["a.io"], from: [slack], confidence: .any)))
        #expect(rule(["a.io"], from: [slack], confidence: .any).covers(rule(["a.io"], from: [slack])))
    }

    @Test func queryAndModifiersNarrow() {
        #expect(!rule(["a.io"], query: ["x"]).covers(rule(["a.io"])))
        #expect(rule(["a.io"], query: ["x"]).covers(rule(["a.io"], query: ["x=1"])))
        #expect(!rule(["a.io"], query: ["x=1"]).covers(rule(["a.io"], query: ["x"])))
        #expect(!rule(["a.io"], modifiers: [.shift]).covers(rule(["a.io"])))
        #expect(rule(["a.io"], modifiers: [.shift, .command]).covers(rule(["a.io"], modifiers: [.shift])))
        #expect(rule(["a.io"]).covers(rule(["a.io"], modifiers: [.shift])))
    }
}

@Suite struct ShadowTests {
    @Test func earlierRuleShadowsLaterOne() {
        let rules = [rule(["github.com"]), rule(["github.com"], path: ["/acme", "/acme/**"]), rule(["acme.io"])]
        #expect(shadows(manual: [], rules: rules) == [nil, .rule(0), nil])
    }

    @Test func specificFirstIsFine() {
        let rules = [rule(["github.com"], path: ["/acme", "/acme/**"]), rule(["github.com"])]
        #expect(shadows(manual: [], rules: rules) == [nil, nil])
    }

    @Test func manualRulesComeFirst() {
        var manual = rule(["*.acme.io"])
        manual.name = "Acme tools"
        let rules = [rule(["jira.acme.io"]), rule(["acme.io"], from: [slack])]
        #expect(shadows(manual: [manual], rules: rules) == [.manual(index: 0, name: "Acme tools"), .manual(index: 0, name: "Acme tools")])
    }

    @Test func manualRuleWithModifierShadowsNothing() {
        let rules = [rule(["acme.io"])]
        #expect(shadows(manual: [rule(["acme.io"], modifiers: [.shift])], rules: rules) == [nil])
    }

    @Test func firstCoveringRuleIsNamed() {
        let rules = [rule(["a.io"]), rule(["a.io"]), rule(["a.io"])]
        #expect(shadows(manual: [], rules: rules) == [nil, .rule(0), .rule(0)])
    }
}

@Suite struct RuleInputTests {
    @Test(arguments: [("github.com", "github.com"), ("  GitHub.COM. ", "github.com"), ("bücher.de", "xn--bcher-kva.de"),
                      ("localhost", "localhost")])
    func hosts(text: String, expected: String) throws {
        #expect(try RuleInput.host(text) == expected)
    }

    @Test(arguments: ["", " ", "https://github.com/acme", "github.com/acme", "*.github.com", "kate@github.com",
                      "github.com:443", "git hub.com", "a..b"])
    func badHosts(text: String) {
        #expect(throws: RuleInputError.self) { try RuleInput.host(text) }
    }

    @Test(arguments: [("", nil), ("  ", nil), ("/", nil), ("/acme", "/acme"), ("/acme/", "/acme"), ("/acme//", "/acme"),
                      ("/acme/design", "/acme/design"), ("/a b", "/a%20b"), ("/a%20b", "/a%20b"), ("/café", "/caf%C3%A9")])
    func folders(text: String, expected: String?) throws {
        #expect(try RuleInput.folder(text) == expected)
    }

    @Test(arguments: ["acme", "/acme?tab=1", "/acme#top", "/acme/*", "/acme/**", "/acme/../x", "/./acme", "/a%zz",
                      "https://github.com/acme"])
    func badFolders(text: String) {
        #expect(throws: RuleInputError.self) { try RuleInput.folder(text) }
    }
}

@Suite struct LinkTestAnswerTests {
    private func config(_ rules: [Rule], unmatched: Open = .ask) -> Config {
        Config(fallback: "helium", unmatched: unmatched, targets: [
            Target(id: "helium", kind: .browser(bundleID: "net.imput.helium", profile: nil)),
            Target(id: "acme", kind: .browser(bundleID: "com.google.Chrome", profile: "Profile 2")),
        ], rules: rules)
    }

    private let environment = RoutingEnvironment(slackTeams: [:], profiles: [:])

    @Test func ruleDecides() {
        var manual = rule(["acme.io"])
        manual.name = "Acme"
        var app = rule(["github.com"], from: [slack])
        app.name = "github.com"
        let config = config([manual, app])
        #expect(LinkTestAnswer(text: "https://acme.io/x", source: nil, config: config, environment: environment, manualCount: 1)
            == LinkTestAnswer(outcome: .target("acme"), detail: "wend.json5 · Acme"))
        #expect(LinkTestAnswer(text: "https://github.com/x", source: slack, config: config, environment: environment, manualCount: 1)
            == LinkTestAnswer(outcome: .target("acme"), detail: "Rule 1 · github.com"))
    }

    @Test func sourceIsRequiredWhenNamed() {
        let config = config([rule(["github.com"], from: [slack])])
        let answer = LinkTestAnswer(text: "https://github.com/x", source: calendar, config: config, environment: environment, manualCount: 0)
        #expect(answer == LinkTestAnswer(outcome: .picker, detail: "No matching rule · Ask each time"))
    }

    @Test func unmatchedUsesFallback() {
        let config = config([], unmatched: .target("helium"))
        let answer = LinkTestAnswer(text: "https://example.com", source: nil, config: config, environment: environment, manualCount: 0)
        #expect(answer == LinkTestAnswer(outcome: .target("helium"), detail: "No matching rule · Use fallback"))
    }

    @Test func askRule() {
        var ask = Rule(name: "Meet", host: ["meet.google.com"], open: .ask)
        ask.name = "Meet"
        let answer = LinkTestAnswer(text: "https://meet.google.com/abc", source: nil, config: config([ask]), environment: environment,
                                    manualCount: 1)
        #expect(answer == LinkTestAnswer(outcome: .picker, detail: "wend.json5 · Meet"))
    }

    @Test func trackingIsCleanedBeforeMatching() {
        let config = config([rule(["acme.io"], query: ["utm_source"])])
        let answer = LinkTestAnswer(text: "https://acme.io/?utm_source=x", source: nil, config: config, environment: environment,
                                    manualCount: 0)
        #expect(answer.outcome == .picker)
    }

    @Test(arguments: ["github.com", "mailto:kate@example.com", "ftp://example.com"])
    func notHTTP(text: String) {
        let answer = LinkTestAnswer(text: text, source: nil, config: config([]), environment: environment, manualCount: 0)
        #expect(answer == LinkTestAnswer(outcome: .notALink, detail: "Enter an HTTP or HTTPS link."))
    }

    @Test func invalidHTTPLinkOnlyCopies() {
        let answer = LinkTestAnswer(text: "https://exa mple.com", source: nil, config: config([]), environment: environment, manualCount: 0)
        #expect(answer.outcome == .notALink)
        #expect(answer.detail.hasPrefix("Not a valid link"))
    }
}
